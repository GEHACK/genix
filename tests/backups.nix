{
  pkgs,
  lib,
  sopsModule,
  loom,
}:
let
  token = "test-token";

  secrets =
    pkgs.runCommand "backups-test-secrets"
      {
        nativeBuildInputs = [
          pkgs.age
          pkgs.openssh
          pkgs.sops
        ];
      }
      ''
        mkdir -p $out
        age-keygen -o $out/key.txt
        ssh-keygen -q -t ed25519 -N "" -f fanout
        cp fanout.pub $out
        { echo 'loom.authToken: ${token}'; echo 'fanout-ssh-key: |'; sed 's/^/  /' fanout; } > plain.yaml
        sops --encrypt --age "$(age-keygen -y $out/key.txt)" plain.yaml > $out/secrets.yaml
        chmod 0400 $out/key.txt
      '';

  # Like GNOME, slow to leave when asked politely.
  stubbornSession = pkgs.writeShellScript "stubborn-session" ''
    trap "" HUP TERM
    exec ${pkgs.coreutils}/bin/sleep infinity
  '';

  # Owns the greeter's D-Bus name and, on Login, has greetd start a session for team.
  stubGreeter =
    pkgs.writers.writePython3Bin "stub-greeter"
      {
        libraries = [ pkgs.python3Packages.dbus-next ];
        flakeIgnore = [ "E501" ];
      }
      ''
        import asyncio
        import json
        import os
        import socket
        import struct

        from dbus_next import BusType
        from dbus_next.aio import MessageBus
        from dbus_next.service import ServiceInterface, method

        NAME = "nl.luukblankenstijn.loom.GreeterService"


        def log_in():
            sock = socket.socket(socket.AF_UNIX)
            sock.connect(os.environ["GREETD_SOCK"])
            request = {"type": "create_session", "username": "team"}
            while True:
                payload = json.dumps(request).encode()
                sock.sendall(struct.pack("=I", len(payload)) + payload)
                length = struct.unpack("=I", sock.recv(4))[0]
                response = json.loads(sock.recv(length))
                if response["type"] == "auth_message":
                    request = {"type": "post_auth_message_response", "response": "team"}
                elif response["type"] != "success":
                    raise SystemExit(f"greetd refused the login: {response}")
                elif request["type"] == "start_session":
                    os._exit(0)
                else:
                    request = {"type": "start_session", "cmd": ["${stubbornSession}"], "env": []}


        class Greeter(ServiceInterface):
            @method()
            def Login(self):
                asyncio.get_running_loop().call_later(0.5, log_in)


        async def main():
            bus = await MessageBus(bus_type=BusType.SYSTEM).connect()
            bus.export("/nl/luukblankenstijn/loom/GreeterService", Greeter(NAME))
            await bus.request_name(NAME)
            await bus.wait_for_disconnect()


        asyncio.run(main())
      '';

  greeterPolicy = pkgs.writeTextDir "share/dbus-1/system.d/nl.luukblankenstijn.loom.GreeterService.conf" ''
    <!DOCTYPE busconfig PUBLIC "-//freedesktop//DTD D-BUS Bus Configuration 1.0//EN"
     "http://www.freedesktop.org/standards/dbus/1.0/busconfig.dtd">
    <busconfig>
      <policy user="greeter">
        <allow own="nl.luukblankenstijn.loom.GreeterService"/>
      </policy>
      <policy context="default">
        <allow send_destination="nl.luukblankenstijn.loom.GreeterService"/>
      </policy>
    </busconfig>
  '';

  seat =
    { config, ... }:
    {
      imports = [ ../modules/teammachine/backup.nix ];

      teammachine.backup.enable = true;

      virtualisation = {
        memorySize = 1024;
        emptyDiskImages = [ 2048 ];
        fileSystems = {
          "/btrfs" = {
            device = "/dev/vdb";
            fsType = "btrfs";
            autoFormat = true;
          };
          "/home/team" = {
            device = "/dev/vdb";
            fsType = "btrfs";
            options = [
              "subvol=team"
              "x-systemd.requires=seat-subvolumes.service"
              "x-systemd.after=seat-subvolumes.service"
            ];
          };
        };
      };

      systemd.services.seat-subvolumes = {
        unitConfig = {
          DefaultDependencies = false;
          RequiresMountsFor = "/btrfs";
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
        };
        path = [ pkgs.btrfs-progs ];
        script = ''
          if [ ! -d /btrfs/team ]; then
            btrfs subvolume create /btrfs/snapshots
            btrfs subvolume create /btrfs/team
            chown team:users /btrfs/team
            chmod 0700 /btrfs/team
          fi
        '';
      };

      users.users.team = {
        isNormalUser = true;
        uid = 1001;
        password = "team";
      };
      users.users.admin = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
      };
      users.users.root.openssh.authorizedKeys.keyFiles = [ (secrets + "/fanout.pub") ];
      services.openssh.enable = true;

      # Stands in for home-manager, which relinks the dotfiles to this machine.
      systemd.services.home-manager-team = {
        wantedBy = [ "multi-user.target" ];
        unitConfig.RequiresMountsFor = "/home/team";
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "team";
        };
        script = "echo ${config.networking.hostName} > /home/team/.relinked";
      };

      services.greetd = {
        enable = true;
        settings.default_session.command = lib.getExe stubGreeter;
      };
      services.dbus.packages = [ greeterPolicy ];
    };
in
pkgs.testers.runNixOSTest {
  name = "backups";

  nodes = {
    geproxy =
      { config, ... }:
      {
        imports = [
          sopsModule
          loom.nixosModules.loom-backend
          ../modules/geproxy/fanout.nix
          ../modules/geproxy/backups.nix
        ];

        _module.args.loom-src = loom;

        virtualisation = {
          memorySize = 2048;
          emptyDiskImages = [ 4096 ];
          fileSystems."/srv/backups" = {
            device = "/dev/vdb";
            fsType = "btrfs";
            autoFormat = true;
          };
        };

        environment.etc."backups-test-key".source = secrets + "/key.txt";
        sops = {
          age.keyFile = "/etc/backups-test-key";
          defaultSopsFile = secrets + "/secrets.yaml";
          secrets = {
            "loom.authToken" = { };
            fanout-ssh-key = { };
          };
        };

        services.buildFanout.sshKeyFile = config.sops.secrets.fanout-ssh-key.path;

        services.loom-backend = {
          enable = true;
          listenAddress = "127.0.0.1:3010";
          dashboardPackage = null;
          authTokenFile = config.sops.secrets."loom.authToken".path;
          contestApi = {
            baseUrl = "http://127.0.0.1:8081";
            username = "loom";
            passwordFile = "${pkgs.writeText "contest-password" "unused"}";
          };
        };

        systemd.services.fake-domjudge = {
          wantedBy = [ "multi-user.target" ];
          before = [ "loom-backend.service" ];
          serviceConfig.ExecStart = "${pkgs.python3}/bin/python3 ${./fake-domjudge.py}";
        };

        geproxy.backups.enable = true;
        systemd.timers.backup-pull.wantedBy = lib.mkForce [ ];

        environment.systemPackages = [
          pkgs.grpcurl
          pkgs.jq
        ];
      };

    seat1 = seat;
    seat2 = seat;
  };

  testScript =
    { nodes, ... }:
    ''
      import json
      import uuid

      ip1 = "${nodes.seat1.networking.primaryIPAddress}"
      ip2 = "${nodes.seat2.networking.primaryIPAddress}"


      def rpc(method, request):
        return json.loads(geproxy.succeed(
          "grpcurl -plaintext -emit-defaults -H 'authorization: Bearer ${token}' "
          f"-protoset {protoset} -d '{json.dumps(request)}' 127.0.0.1:3010 {method}"
        ))


      # Stands in for loomd, which would report the address of the test driver's shared network.
      def register(ip):
        geproxy.succeed(
          f"systemd-run --collect --unit=station-{ip} --setenv=PATH=/run/current-system/sw/bin sh -c "
          "\"sleep infinity | grpcurl -plaintext -H 'authorization: Bearer ${token}' "
          f"-H 'x-loom-station-ip: {ip}' -H 'x-loom-station-label: team' "
          f"-protoset {protoset} -d @ 127.0.0.1:3010 station.v1.StationService/Subscribe\""
        )
        geproxy.wait_until_succeeds(f"curl -fs 127.0.0.1:3010/api/inventory | grep -qF '\"{ip}\"'")


      def listed(team):
        return geproxy.succeed(f"backups team {team}").split()


      def state():
        return json.loads(geproxy.succeed("backups state"))


      def team_ip(team):
        return next(t["ip"] for t in state()["teams"] if t["id"] == team)


      def unassigned():
        return [t["id"] for t in state()["teams"] if t["unassigned"]]


      def history():
        return json.loads(geproxy.succeed("backups history"))[0]


      def output_of(record):
        return geproxy.succeed(f"backups log {record['log']}")


      def marker(machine):
        return machine.succeed("cat /home/team/marker").strip()


      def write_marker(machine, text):
        machine.succeed(f"su team -c 'echo {text} > /home/team/marker'")


      def domjudge_ip(team):
        return geproxy.succeed(
          f"curl -fs 127.0.0.1:8081/api/v4/users | jq -r '.[] | select(.team_id == \"{team}\") | .ip'"
        ).strip()


      start_all()
      geproxy.wait_for_unit("fake-domjudge.service")
      geproxy.wait_for_unit("loom-backend.service")
      geproxy.wait_for_open_port(3010)
      for seat in [seat1, seat2]:
        seat.wait_for_unit("sshd.service")
        seat.wait_for_unit("home-manager-team.service")
        seat.wait_for_unit("greetd.service")
      protoset = geproxy.succeed(
        "grep -om1 '/nix/store/[a-z0-9]*-loom.protoset' \"$(readlink -f \"$(which backups)\")\""
      ).strip()
      register(ip1)
      register(ip2)

      with subtest("backups of both seats, linked to the team that sits there"):
        geproxy.succeed(f"backups assign 1 {ip1}")
        write_marker(seat1, "one")
        geproxy.succeed("systemctl start backup-pull.service")
        geproxy.succeed(f"ls /srv/backups/{ip2}/team.*")
        original = listed("1")
        assert len(original) == 1 and original[0].startswith(f"{ip1}/team."), original
        original = original[0]

      with subtest("the map reaches the state"):
        map_id = rpc("map.v1.MapService/CreateMap", {"name": "hall"})["map"]["id"]
        seat = str(uuid.uuid4())
        rpc("map.v1.MapService/UpdateMap", {"id": map_id, "updated": [
          {"wall": {"id": str(uuid.uuid4()), "start": {"x": 0, "y": 0}, "end": {"x": 800, "y": 0}}},
          {"seat": {"id": seat, "location": {"x": 100, "y": 100}, "rotation": "ROTATION_90"}},
        ]})
        rpc("map.v1.MapService/AssignStationToSeat", {"seatId": seat, "stationIp": ip1})
        rpc("admin.v1.ContestService/SetMap", {"contestId": "test", "mapId": map_id})
        hall = state()["map"]
        assert hall["walls"] == [{"x1": 0, "y1": 0, "x2": 800, "y2": 0}], hall
        assert hall["seats"] == [{"x": 100, "y": 100, "rotation": 90, "ip": ip1}], hall

      with subtest("moving off a dead seat"):
        seat2.succeed("mkdir /home/team/.gvfs && mount -t tmpfs none /home/team/.gvfs")
        seat1.shutdown()
        geproxy.succeed(f"systemctl stop station-{ip1}.service")
        geproxy.succeed(f"backups move 1 {ip2} --login --by test")
        assert marker(seat2) == "one"
        seat2.succeed("test \"$(stat -c %U /home/team/marker)\" = team")
        seat2.succeed("grep -qx seat2 /home/team/.relinked")
        seat2.succeed("loginctl show-user team")
        assert domjudge_ip("1") == ip2
        record = history()
        assert record["result"] == "ok" and record["by"] == "test" and record["from"] == ip1, record
        assert f"backups: restoring /home/team on {ip2}" in output_of(record), output_of(record)

      with subtest("an occupied seat is refused"):
        geproxy.fail(f"backups move 2 {ip2}")
        assert marker(seat2) == "one"
        refused = history()
        assert refused["result"] == "failed" and "belongs to Alpha" in output_of(refused), refused

      with subtest("rolling back, with a backup first"):
        write_marker(seat2, "two")
        # Only the team itself could read this, before admins are let in.
        seat2.succeed("su team -c 'chmod 600 /home/team/marker'")
        before = len(listed("1"))
        geproxy.succeed(f"backups rollback 1 {original} --backup-first")
        assert marker(seat2) == "one"
        assert len(listed("1")) == before + 1, listed("1")
        # The files set aside are for admins, not for whoever sits here next.
        replaced = seat2.succeed("ls -d /btrfs/team.replaced-*").strip()
        assert seat2.succeed(f"su admin -c 'cat {replaced}/marker'").strip() == "two"
        seat2.fail(f"su team -c 'cat {replaced}/marker'")
        seat2.fail("su team -c 'ls /btrfs'")
        # A subvolume the team made itself does not get in the way.
        seat2.succeed("su team -c 'btrfs subvolume create /home/team/nested'")
        for _ in range(2):
          geproxy.succeed(f"backups rollback 1 {listed('1')[-1]}")
          assert marker(seat2) == "two"
        assert len(seat2.succeed("ls -d /btrfs/team.replaced-*").split()) == 1

      with subtest("moving while loom is down"):
        write_marker(seat2, "three")
        geproxy.succeed("backups now 1")
        geproxy.succeed("systemctl stop loom-backend.service")
        seat1.start()
        seat1.wait_for_unit("sshd.service")
        seat1.wait_for_unit("greetd.service")
        status, output = geproxy.execute(f"backups move 1 {ip1}")
        assert status == 3, output
        assert marker(seat1) == "three"
        assert team_ip("1") == ip1
        assert unassigned() == ["1"], state()
        # A backup in between does not forget that the seat still has to be assigned.
        geproxy.succeed("backups now 1")
        assert team_ip("1") == ip1
        assert history()["action"] == "now" and history()["backup"] == listed("1")[-1], history()
        assert unassigned() == ["1"], state()
        # The team is not on the old seat any more, whatever loom last said.
        write_marker(seat1, "four")
        geproxy.succeed("systemctl start backup-pull.service")
        assert listed("1")[-1].startswith(f"{ip1}/"), listed("1")
        geproxy.fail(f"backups move 2 {ip1}")
        geproxy.succeed("systemctl start loom-backend.service")
        geproxy.wait_for_open_port(3010)
        geproxy.succeed(f"backups assign 1 {ip1}")
        assert domjudge_ip("1") == ip1
        assert unassigned() == [], state()

      with subtest("a cut off line in the history"):
        lines = int(geproxy.succeed("wc -l < /srv/backups/history.jsonl"))
        geproxy.succeed("printf '{\"time\":\"2026' >> /srv/backups/history.jsonl")
        geproxy.succeed("systemctl start backup-pull.service")
        geproxy.succeed("backups now 1")
        assert history()["action"] == "now" and team_ip("1") == ip1, history()
        assert len(json.loads(geproxy.succeed("backups history"))) == lines + 1

      with subtest("the state says how full the disk is"):
        assert state()["disk_used"] < 50, state()
        free = int(geproxy.succeed("df --output=avail -B1 /srv/backups | tail -1"))
        geproxy.succeed(f"fallocate -l {free * 93 // 100} /srv/backups/fill && sync")
        assert state()["disk_used"] >= 90, state()
        geproxy.succeed("rm /srv/backups/fill && sync")

      with subtest("a seat that still holds the files of a team that left"):
        stations = {s["ip"]: s for s in state()["stations"]}
        assert stations[ip2]["leftover"] == "Alpha", stations
        assert stations[ip1]["leftover"] is None, stations
        geproxy.succeed("install -m 0400 -o nobody /run/secrets/loom.authToken /tmp/token")
        for command in ["state", "history", "team 1", f"log {history()['log']}"]:
          geproxy.succeed(f"su nobody -s /bin/sh -c 'LOOM_TOKEN_FILE=/tmp/token backups {command}'")

      with subtest("asking a dead seat for a fresh backup still moves the team"):
        seat1.shutdown()
        output = geproxy.succeed(f"backups move 1 {ip2} --fresh")
        assert "is not reachable, so the latest backup is used" in output, output
        assert marker(seat2) == "four"
        seat1.start()
        seat1.wait_for_unit("sshd.service")
        seat1.wait_for_unit("greetd.service")
        geproxy.succeed(f"backups move 1 {ip1}")

      with subtest("moving with a fresh backup of the old seat"):
        write_marker(seat1, "five")
        geproxy.succeed(f"backups move 1 {ip2} --fresh")
        assert marker(seat2) == "five"

      with subtest("a move works on a full disk"):
        # Large enough that btrfs does not tuck it away in its metadata.
        rpc("map.v1.MapService/UpdateMap", {"id": map_id, "updated": [
          {"wall": {"id": str(uuid.uuid4()), "start": {"x": 0, "y": y}, "end": {"x": 800, "y": y}}}
          for y in range(200)
        ]})
        geproxy.execute("cd /srv/backups; for size in 1M 4k; do dd if=/dev/zero of=fill.$size bs=$size; sync; done")
        geproxy.fail("head -c 8000 /dev/zero > /srv/backups/probe")
        assert state()["disk_used"] >= 99, state()
        output = geproxy.succeed(f"backups move 1 {ip1} 2>&1")
        assert "could not save what loom reports" in output, output
        assert "could not write this to the history" in output, output
        assert marker(seat1) == "five" and domjudge_ip("1") == ip1
        geproxy.succeed("rm /srv/backups/fill.* /srv/backups/probe && sync")
        geproxy.fail("ls /srv/backups/.loom.json.*")
        geproxy.succeed(f"backups move 1 {ip2}")
        assert history()["to"] == ip2, history()

      with subtest("a team or machine another command works on is refused"):
        for held, command in [
          (ip1, f"move 1 {ip1}"),
          (ip2, f"move 1 {ip1}"),
          (ip2, "now 1"),
          ("team-1", "now 1"),
        ]:
          lock = f"/run/lock/backups-job-{held}.lock"
          geproxy.succeed(f"systemd-run --collect --unit=other-command --setenv=PATH=/run/current-system/sw/bin flock {lock} sleep infinity")
          geproxy.wait_until_fails(f"flock -n {lock} true", timeout=30)
          output = geproxy.fail(f"backups {command} 2>&1")
          assert "is busy with another command" in output, output
          geproxy.succeed("systemctl stop other-command.service")
        assert marker(seat2) == "five"
        assert team_ip("1") == ip2
        geproxy.succeed("backups now 1")

      with subtest("arguments that are not what they should be"):
        geproxy.succeed(f"backups assign 2 {ip1}")
        geproxy.succeed("backups now 2")
        other = listed("2")[-1]
        geproxy.fail("backups move 1 '1.2.3.4;id'")
        geproxy.fail(f"backups rollback 1 {other}")
        geproxy.fail(f"backups move 1 {ip1} --backup '{original};id'")
        geproxy.fail("backups now '../1'")
        geproxy.fail("backups log ../history.jsonl")
        assert marker(seat2) == "five"

      # Last: it leaves the seat halfway a restore.
      with subtest("a machine that freezes halfway does not hold a command for hours"):
        seat2.succeed("team-restore --login")
        geproxy.succeed(
          "systemd-run --unit=frozen --setenv=PATH=/run/current-system/sw/bin "
          f"$(which backups) rollback 1 {listed('1')[-1]}"
        )
        # The stubborn session makes this step take ten seconds.
        geproxy.wait_until_succeeds("journalctl -u frozen | grep -q 'restoring /home/team'", timeout=30)
        seat2.send_monitor_command("stop")
        geproxy.wait_until_succeeds("systemctl is-failed frozen.service", timeout=90)
        assert history()["result"] == "failed", history()
        seat2.send_monitor_command("cont")
    '';
}
