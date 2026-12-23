{ pkgs }:
let
  # In the store on purpose: made for this test only.
  key = pkgs.runCommand "fanout-test-key" { nativeBuildInputs = [ pkgs.openssh ]; } ''
    mkdir $out
    ssh-keygen -q -t ed25519 -N "" -f $out/key
  '';

  # Stands in for a system closure and notes what it was asked to do.
  system =
    name: extra:
    pkgs.writeTextFile {
      name = "nixos-system-${name}";
      destination = "/bin/switch-to-configuration";
      executable = true;
      text = ''
        #!${pkgs.runtimeShell}
        echo "${name} $1" >> /root/switched
        ${extra}
      '';
    };
  old = system "old" "";
  new = system "new" "";
  slow = system "slow" "sleep 600";
in
pkgs.testers.runNixOSTest {
  name = "fanout";

  nodes = {
    geproxy = {
      imports = [ ../modules/geproxy/fanout.nix ];

      services.buildFanout = {
        enable = true;
        inventoryUrl = "file:///etc/inventory";
        sshKeyFile = "/run/fanout-key";
        sshOpts = [
          "-o"
          "UserKnownHostsFile=/dev/null"
          "-o"
          "StrictHostKeyChecking=no"
        ];
      };

      environment.etc.inventory.text = ''["laptop"]'';
      systemd.tmpfiles.rules = [ "C /run/fanout-key 0400 deploy deploy - ${key}/key" ];
      nix.settings.experimental-features = [ "nix-command" ];
      virtualisation.additionalPaths = [
        old
        new
        slow
      ];
    };

    laptop = {
      services.openssh.enable = true;
      environment.etc."ssh/authorized_keys.d/root" = {
        source = "${key}/key.pub";
        mode = "0444";
      };
    };
  };

  testScript = ''
    import shlex

    # The commands nixos-rebuild sends over ssh.
    def set_profile(system):
      return f"nix-env -p /nix/var/nix/profiles/system --set {system}"

    def activate(system, action):
      return (
        "systemd-run -E LOCALE_ARCHIVE -E NIXOS_INSTALL_BOOTLOADER --collect --pipe --quiet "
        f"--unit=nixos-rebuild-switch-to-configuration {system}/bin/switch-to-configuration {action}"
      )

    def relay(command, run="runuser -u deploy --"):
      return (
        f"{run} env HOME=/var/lib/fanout PATH=/run/current-system/sw/bin "
        f"SSH_ORIGINAL_COMMAND={shlex.quote(command)} fanout-dispatch"
      )

    def switched():
      return laptop.succeed("cat /root/switched").splitlines()

    def boots():
      return laptop.succeed("readlink -f /nix/var/nix/profiles/system").strip()

    start_all()
    geproxy.wait_for_unit("multi-user.target")
    laptop.wait_for_unit("sshd.service")

    with subtest("switch activates a system and boots it from now on"):
      geproxy.succeed(relay(set_profile("${old}")), relay(activate("${old}", "switch")))
      assert switched() == ["old switch"], switched()
      assert boots() == "${old}", boots()

    with subtest("test activates the system it names, only until the next boot"):
      geproxy.succeed(relay(activate("${new}", "test")))
      assert switched()[-1] == "new test", switched()
      assert boots() == "${old}", boots()

    with subtest("a command without an action is refused"):
      geproxy.fail(relay("${new}/bin/switch-to-configuration"))
      assert switched()[-1] == "new test", switched()

    with subtest("a laptop that freezes halfway does not hold the deploy"):
      geproxy.succeed(relay(activate("${slow}", "test"), "systemd-run --unit=frozen --uid=deploy"))
      laptop.wait_until_succeeds("grep -q slow /root/switched")
      laptop.send_monitor_command("stop")
      # Cleanup waits for ever on a VM that is still stopped, also after a failure.
      try:
        geproxy.wait_until_succeeds("systemctl is-failed frozen.service", timeout=90)
      finally:
        laptop.send_monitor_command("cont")
  '';
}
