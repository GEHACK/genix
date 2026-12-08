Applies to `docs/`: the public contestant site (`docs/CNAME`), a Jekyll site on the `github-pages` gem with the cayman theme. Nothing in the flake or any workflow in this repo builds it.

## Verify
- No check in this repo covers `docs/`. Local preview per `docs/Gemfile`, from `docs/`: `bundle install`, then `bundle exec jekyll serve`.

## Rules
- Published to everyone: never add internal IPs, operator names, ssh/deploy details, key holders or secrets.
- Every contestant-facing claim mirrors Nix; change both in the same commit, and check the Nix side before editing text:
  - `mygcc`/`mygpp` flags in `docs/index.md` ↔ `users/team/languages.nix`.
  - VS Code `-std=gnu++23` / `-std=gnu23` ↔ `users/team/vscode.nix`; JDK 25 ↔ `jdk = toolchainPkgs.jdk25` in `modules/teammachine/languages.nix`.
  - "Good to know": Nix commands blocked ↔ `users/team/nix-block.nix`; WiFi/Bluetooth off ↔ `boot.blacklistedKernelModules` in `modules/teammachine/networking.nix`; USB ↔ `modules/teammachine/usbguard.nix`; locked homepage ↔ `users/common/firefox.nix`; power off/reboot/log out disabled and USB drives never mounted ↔ `modules/teammachine/lockdown.nix`.
  - `docs/build.md` ISO facts (filename, hostname `gehack-iso`, GDM autologin, wifi/bluetooth on, sudo rules) ↔ `hosts/teammachine-iso/configuration.nix`; DOMjudge demo URL ↔ `isoSpecialArgs.dj_url` in `flake.nix`.
  - Keyboard layouts ↔ `activeKeyboards` in `users/team/gnome.nix`; default printer name **printer** ↔ `ensureDefaultPrinter` in `modules/teammachine/printer.nix`.
  - Command-line tools list in `docs/index.md` ↔ `users/team/misc-packages.nix` (and `vim-full` in `users/team/ides.nix` for gvim).
  - JetBrains "IdeaVim off by default" ↔ `ideaVimOff` in `users/team/ides.nix`.
  - "Typing is counted, not recorded" ↔ `modules/teammachine/typing-stats.nix` and `assets/typing-stats.py`: counters only, never key codes or text.
- `docs/build.md` calls the ISO "the same" system as a real team machine; it is a fork (GDM instead of the greeter, no printer, trackpad toggle, usbguard, streams, typing counters or remote desktop). Check `hosts/teammachine-iso/configuration.nix` before describing a teammachine feature there.

## Traps
- Keep the empty `---`/`---` front matter at the top of `docs/assets/css/style.scss`; without it Jekyll does not process the Sass and the theme overrides vanish.
- Every push to `main` touching `docs/**` except `docs/AGENTS.md` mails the commit subjects, a diffstat and the compare link to the contest director (`.github/workflows/website-update-mail.yml`). Batch site edits, and write subjects for that reader.
