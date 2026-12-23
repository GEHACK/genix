Applies to `users/`: home-manager modules wired by `mkHomeManager` in `flake.nix`. `team` loads on teammachine and teammachine-iso; `users/gehack` loads as `admin_user` (`flake.nix`, default `gehack`) on teammachine, geproxy and utility, and as user `admin` on the ISO; `users/common` (shared module) loads on all four; judgehost and cds load none.

## Verify
- Evaluate with the root `## Verify` command: `teammachine` and `teammachine-iso` for `users/team/`; those two plus `geproxy` and `utility` for `users/common/` or `users/gehack/`.
- After changing a `users` mapping in `flake.nix`: `nix eval --json .#nixosConfigurations.<host>.config.home-manager.users --apply builtins.attrNames` must still list the users above.

## Rules
- Register a new file in the `imports` of `users/common/default.nix`, `users/team/default.nix` or `users/gehack/default.nix`, or it never loads.
- Declare HM toggles as `options.teammachine.<feature>` and gate with `lib.mkIf`. Hosts set them via `teammachine.users.<user>` (`hosts/teammachine/configuration.nix`, `hosts/teammachine-iso/configuration.nix`); geproxy and utility set `home-manager.users.${admin_user}.teammachine.*` directly (`hosts/geproxy/configuration.nix`, `modules/utility/users.nix`). Rename an option at every one of these sites.
- `pkgs` here is the system `pkgs` (`useGlobalPkgs = true` in `flake.nix`): put overlays and `nixpkgs.config` in a system module, not in `users/`.
- `users/team/languages.nix` wrapper flags (`mygcc`, `mygpp`, `mypython`, `myjavac`, `myjava`, `mykotlinc`, `mykotlin`) and the VS Code build tasks in `users/team/vscode.nix` are published to contestants: update `docs/index.md` (and the `README.md` toolchain list) in the same change.
- `myjava`/`mykotlin` run flags (`-XX:+UseSerialGC -Xss64m -Xms1920m -Xmx1920m`) mirror the judge's run scripts; change them only together with the judge.
- IDE and LSP JDKs come from `pkgs.contestToolchain.jdk` (Eclipse and NetBeans in `users/team/ides.nix`, jdtls in `users/common/neovim.nix`), never a plain `pkgs.jdk*`. Eclipse itself comes from `pkgs.toolchainPkgs` (parameter `jdk`), so its GTK/WebKit libraries match that JDK's glibc; the system `pkgs.eclipses` crashes the JVM at startup. Its wrapper also points EGL and GBM at `pkgs.toolchainPkgs.mesa`: without that WebKit aborts and the Welcome page and Javadoc popups are blank.
- Do not weaken `users/team/nix-block.nix` (unconditional for `team`) or the Firefox `policies` in `users/common/firefox.nix` (extension block, locked homepage) without explicit approval: they are contest lockdown.
- The only specialArgs used here are `dj_url` and `docs_url`; the ISO overrides both via `isoSpecialArgs` → `extraSpecialArgs`, so never hardcode the judge or DevDocs URL.
- JetBrains IDEs come from `users/team/jetbrains-ides.nix` (a plain function, not a module: never add it to `imports`). Use it in every file that references an IDE (`ides.nix`, `intellij.nix`), never `pkgs.intellij-idea`/`pkgs.clion`/`pkgs.pycharm`, or the unwrapped IDE lands in the closure next to the copy. A CLion version bump changes both `permittedInsecurePackages` names in the teammachine and ISO hosts.

## Traps
- `users/team/gnome.nix` turns off idle blank, lock, dim and sleep for `team`: teams do not know the account password, so a locked session locks them out (and blacks out the desktop stream). Do not remove these keys.
- `modules/teammachine/networking.nix` reads `home-manager.users.team.teammachine.streams.{enable,port}` (declared in `users/team/streams.nix`) via `lib.attrByPath … null`; renaming the option silently closes the streams port with no eval error.
- `chroot/Containerfile` copies `users/team/languages.nix` by path; renaming it breaks the CI image build on the next push to `main`.
- `pkgs.netbeans.override { jdk21 = …; }` uses nixpkgs' parameter name; the JDK passed is the contest JDK 25. Do not "fix" the name.
- Keep `-std=gnu++23` in `C_Cpp.default.compilerArgs` (`users/team/vscode.nix`): cpptools copies those args into the generated "C/C++: g++ build active file" debug task, which otherwise compiles as gnu++17.
