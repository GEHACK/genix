Applies to `hosts/*/` (all six hosts) and the host-facing rules of `modules/cds/` and `modules/utility/`.

## Verify
- Evaluate every host you touched with the root `## Verify` command; it also works for `teammachine-iso`.
- After editing a `disko.nix`: `nix eval --json .#nixosConfigurations.<host>.config.disko.devices.disk --apply 'd: builtins.mapAttrs (_: v: v.device) d'` and compare with the table.

## Rules
- `disko.nix` wipes its devices on install; a wrong `device` destroys the wrong disk. There is no `hardware-configuration.nix`: hardware facts are hand-written, never generate one.

| Host | Device | Root |
|---|---|---|
| teammachine | `/dev/nvme0n1` | `100%` (btrfs) |
| cds | `/dev/nvme0n1` | `450G` |
| judgehost | `/dev/vda` | `450G` |
| utility | `/dev/nvme0n1` | `100%` of `imageSize = "16G"` |
| geproxy | `/dev/sda` | `100%`; `/dev/sdb` is btrfs `/srv/backups` |

- Keep the fixed root sizes on the other hosts: the rest of the disk stays unallocated on purpose, for faster imaging. teammachine takes the whole disk.
- geproxy: `/dev/sdb` holds the teammachine home backups (`modules/geproxy/backups.nix`); there is no raid and no fallback boot disk.
- Every host except the ISO needs an age key at `/etc/sops/hostkey` (`modules/sops.nix`): teammachine and judgehost each their own, for `secrets-teammachine.yaml` and `secrets-judgehost.yaml`; the others the shared one, for `secrets.yaml`. Nothing in the repo provisions it (`modules/image.nix` only passes it into the utility image), and without it no secret decrypts, including the `neededForUsers` `hashed-password`.
- Keep hostname `cds`: geproxy's default upstream is `cds.local` (`modules/geproxy/cds.nix`), announced by Avahi (`modules/cds/mdns.nix`). teammachine and judgehost get `networking.hostName` from their role `networking.nix`; do not set it in their host files.
- `fanout_pubkey` (geproxy's deploy relay) is a root key on teammachine, utility, judgehost (`modules/judgehost/users.nix`) and cds; geproxy and the public ISO lack it (the ISO carries no SSH keys). A new host deployed through fanout needs it in its role `users.nix`.
- `services.loomd.label` (turns on loomd and its `loom.authToken` secret) and `monitoring.enable` are per-host: set in `hosts/judgehost` and `hosts/utility`, in `modules/teammachine/station.nix` for teammachine, label only on cds. `geproxy.monitoring.enable` is the metrics receiver, not this exporter.
- utility: leave `utility.presentation.contestId` at `__CONTEST__` (geproxy's `cds` site substitutes `contest_id` via `rewriteContest`), and keep `modules/utility/power.nix` plus the dconf idle settings in `modules/utility/desktop.nix`: the projector must never sleep or lock.
- judgehost and utility import `modules/teammachine/{geproxy,netboot}.nix` by path; netboot reads `teammachine.geproxy.*`, so keep both imports.

## Traps
- `teammachine-iso` is a fork: no `disko.nix`, and `disabledModules = [ ../../modules/users.nix ]` with users re-declared inline using a literal `hashedPassword`. Never copy that into a real host; they use the sops `hashed-password`.
- The ISO imports nine `modules/teammachine/*.nix` files by path, not `modules/teammachine/default.nix`: new teammachine files do not reach it and renames break it.
