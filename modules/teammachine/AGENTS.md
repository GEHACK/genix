Applies to `modules/teammachine/`: the contestant laptop role. Single files are also imported by path into the ISO, judgehost, utility and the RDP test.

## Verify
- Evaluate `teammachine` with the root `## Verify` command, plus every other importer of the file you edited:
  - `desktop`, `geproxy`, `languages`, `locale`, `printer`, `netboot`, `splash`, `usbguard` or `user-tools.nix`: `teammachine-iso`.
  - `geproxy.nix` or `netboot.nix`: `judgehost` and `utility`. `languages.nix`: `judgehost` (its judge chroot is built from `contestToolchain`).
- Ruleset edits: read the rendered result with `nix eval --raw .#nixosConfigurations.teammachine.config.networking.nftables.ruleset`.

## Rules
- `networking.nix` holds the only firewall (inline nftables, `policy drop` on input, forward and output). A service that calls geproxy needs its port in `toGeproxy.tcp`/`.udp`, or its traffic is dropped.
- An inbound TCP service needs its port in `fromTrusted` (accepted only from geproxy and `admin_subnet`). Inbound UDP has no list, so write a rule like the loom video one.
- In the ruleset, use the `geproxy` let-binding, never a literal `@geproxy`: `set geproxy` exists only when `teammachine.geproxy.discover` is on.
- Services reach geproxy via `config.teammachine.geproxy.host` (mDNS name or IP), never `geproxy_ip` directly; with discover on, `geproxy_ip` is wrong and the `judge` extraHosts entry is gone.
- Build `contestToolchain` from `final.toolchainPkgs` (the `nixpkgs-toolchain` input, exposed by `packageOverlays` in `flake.nix`), never from `final` or `prev` directly: the system nixpkgs must not decide contest compiler versions. The kotlin pin is applied inside `contestToolchain`; `pkgs.kotlin` is the unpinned system one.
- `contestToolchain.kotlin` is built with `jre = jdk` (the contest JDK 25); keep that override when changing `jdk`, or kotlin runs on a different JVM than javac.
- Every attr of `contestToolchain` lands in the judge chroot (`modules/judgehost/chroot.nix` takes `lib.attrValues`, passed in by `flake.nix`). Adding or renaming an attr changes what the judge runs.
- `backup.nix` keeps `/btrfs` at `0750 root:wheel`: it holds the home folders a restore sets aside (possibly another team's) and the backup snapshots. Never open it to `team`.
- Keep the lockdown: `iwlwifi`/`btusb` blacklist and NetworkManager polkit deny (`networking.nix`), disabled sleep/suspend/hibernate targets (`desktop.nix`), `teammachine.usbguard.enable` (`usbguard.nix`, on in `hosts/teammachine/configuration.nix`), and `lockdown.nix` (polkit deny of login1 power actions and udisks2 for non-root, ignored power key, no automount, no log-out).

## Traps
- Do not limit `nix.settings.allowed-users` to root and `wheel`: home-manager sets up `team` through the nix daemon, so `home-manager-team.service` fails (tested in a VM). `team` having the daemon is accepted: the laptop firewall only lets traffic reach geproxy.
- `lockdown.nix` and `networking.nix` are deliberately not imported by `teammachine-iso`: the public ISO keeps power-off, USB mounting and internet access.
- `default.nix` reaches only the teammachine host. A new file there never reaches the ISO; add it to `hosts/teammachine-iso/configuration.nix` too if the ISO needs it.
- The by-path files (the nine above, and `remote-desktop.nix` for `tests/teammachine-rdp.nix`) must not be renamed or start depending on a non-imported sibling (`boot`, `greeter`, `station`, `users`, `remote-desktop`). `netboot.nix` and `printer.nix` already need `geproxy.nix`.
- `networking.nix` reads `teammachine.remoteDesktop` and `services.greetd.loom-greeter` with `or { enable = false; }`, and the streams port with `lib.attrByPath` (see `users/AGENTS.md`), because the ISO imports none of their modules; keep those guards.
- `networking.firewall.allowedUDPPorts` in `geproxy.nix` does nothing here (firewall disabled; mDNS is accepted by `networking.nix`) but is live on judgehost and utility, which import the file and run the stock firewall. Do not delete it as dead code.
- `printer.nix`: keep `ppdOptions` `Duplex = "None"` / `sides-default = "one-sided"`. cuproxy forwards jobs as they are, and the upstream queue duplexes any job without `sides`. `ensure-printers` restarts on `assets/printer.ppd` changes; the queue name `printer` is shown to contestants in `docs/index.md`.
