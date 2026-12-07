{ pkgs, lib, ... }:
let
  loomStub = pkgs.writers.writePython3Bin "loom-stub" { flakeIgnore = [ "E501" ]; } ''
    import json
    from http.server import BaseHTTPRequestHandler, HTTPServer


    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            if self.path != "/api/team-info/192.168.1.1":
                self.send_error(404)
                return
            body = json.dumps({"id": "t42", "name": "Test Team", "ip": "192.168.1.1"}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *args):
            pass


    HTTPServer(("127.0.0.1", 8099), Handler).serve_forever()
  '';
in
pkgs.testers.runNixOSTest {
  name = "teammachine-violations";

  nodes.machine = {
    imports = [
      ../modules/violations
      ../modules/teammachine/geproxy.nix
      ../modules/teammachine/networking.nix
      ../modules/teammachine/usbguard.nix
    ];

    _module.args = {
      geproxy_ip = "192.168.1.2";
      admin_subnet = "10.0.1.0/24";
      imaged_port = 8080;
    };

    users.users.team = {
      isNormalUser = true;
      password = "hunter3";
    };

    # Gives the station-IP probe a route; the node's own address is 192.168.1.1.
    networking.defaultGateway = {
      address = "192.168.1.254";
      interface = "eth1";
    };

    teammachine.usbguard.enable = true;
    virtualisation.qemu.options = [ "-device qemu-xhci,id=gehackxhci" ];
    environment.systemPackages = [ pkgs.curl ];

    violations = {
      enable = true;
      role = "station";
      loomUrl = "http://127.0.0.1:8099";
    };

    systemd.services.loom-stub = {
      wantedBy = [ "multi-user.target" ];
      serviceConfig.ExecStart = lib.getExe loomStub;
    };
  };

  testScript = ''
    import json
    import os
    import shlex

    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("loom-stub.service")
    machine.wait_for_unit("gehack-violations-audit.service")
    machine.wait_for_unit("gehack-violations.service")

    uid = machine.succeed("id -u team").strip()

    def as_team(cmd):
      # pam_loginuid gives real sessions an auid; set it by hand, runuser keeps it
      inner = f"echo {uid} > /proc/self/loginuid && exec runuser -u team -- sh -c {shlex.quote(cmd)}"
      return machine.execute("sh -c " + shlex.quote(inner))

    def events(kind):
      out = machine.succeed("journalctl -u gehack-violations.service -o cat")
      found = []
      for line in out.splitlines():
        try:
          event = json.loads(line)
        except ValueError:
          continue
        if isinstance(event, dict) and event.get("kind") == kind:
          found.append(event)
      return found

    def wait_event(kind, check):
      hit = []

      def ready(_):
        hit[:] = [e for e in events(kind) if check(e)]
        return bool(hit)

      retry(ready, 60)
      return hit[0]

    def argv_of(event):
      return event["detail"].get("argv") or []

    def nix_with_argv():
      return [e for e in events("nix") if argv_of(e)]

    with subtest("dropped egress of the contest user is reported with its team"):
      machine.execute("curl -s --max-time 3 http://1.1.1.2/")
      as_team("curl -s --max-time 3 http://1.1.1.1/")
      event = wait_event("egress", lambda e: e["detail"]["dst"] == "1.1.1.1")
      assert event["detail"]["dport"] == "80", event
      assert event["ip"] == "192.168.1.1", event
      assert event["team_name"] == "Test Team", event
      assert event["team_lookup"] == "ok", event
      assert not [e for e in events("egress") if e["detail"]["dst"] == "1.1.1.2"]

    with subtest("sudo by the contest user is reported"):
      as_team("sudo -n true")
      event = wait_event("privesc", lambda e: argv_of(e)[:2] == ["sudo", "-n"])
      assert os.path.basename(event["detail"]["exe"]) == "sudo", event
      assert event["team_name"] == "Test Team", event

    with subtest("running nix around the PATH wrapper is reported"):
      as_team("/run/current-system/sw/bin/nix --version")
      wait_event("nix", lambda e: "--version" in argv_of(e))
      before = len(nix_with_argv())
      machine.succeed("nix --version")
      machine.sleep(3)
      assert len(nix_with_argv()) == before

    with subtest("the nix wrapper reports the blocked command"):
      as_team("logger -t gehack-nix-block -- 'nix-shell -p hello'")
      wait_event("nix", lambda e: e["detail"].get("via") == "wrapper" and e["detail"]["command"] == "nix-shell -p hello")

    with subtest("a blocked USB device is reported"):
      machine.send_monitor_command("device_add usb-kbd,bus=gehackxhci.0,id=gehackkbd")
      event = wait_event("usb", lambda e: "0627:0001" in e["detail"]["rule"])
      assert event["detail"]["target"] == "block", event

    with subtest("a tty login of the contest user is reported"):
      machine.wait_until_tty_matches("1", "login: ")
      machine.send_chars("team\n")
      machine.wait_until_tty_matches("1", "Password: ")
      machine.send_chars("hunter3\n")
      wait_event("login", lambda e: e["detail"]["service"] == "tty")
  '';
}
