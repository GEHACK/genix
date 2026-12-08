---
title: GEHACK Contest Environment
description: What you get on a team workstation — editors, compilers, tooling, and how to submit
---

A standard **GNOME desktop on NixOS 26.05**. Firefox is the browser: it sits in the dock
and opens on the contest judge when you log in. Everything below is installed and ready the
moment you log in — nothing to set up.

> Want to run this environment yourself? See **[The GEHACK Live Image](build.md)**.

## Desktop

| | |
|---|---|
| Operating system | NixOS 26.05 |
| Desktop | GNOME (Wayland) |
| Browser | Firefox |
| Keyboard layouts | US and NL (switch from the GNOME top bar) |
| Shell | Bash by default; Zsh is installed too (with autosuggestions and syntax highlighting) |
| Trackpad | Press <kbd>Super</kbd>+<kbd>T</kbd> (or the laptop's touchpad key), or run **Toggle Trackpad**, to switch it off while typing and back on |

## Languages & compilers

| Language | Toolchain | Notes |
|----------|-----------|-------|
| C | GCC | `gnu23` standard; `gdb` and `cmake` included |
| C++ | GCC (g++) | `gnu++23` standard; `gdb` and `cmake` included |
| Python | CPython 3 & PyPy 3 | Both interpreters installed; PyPy for speed |
| Java | JDK 25 | `JAVA_HOME` preset |
| Kotlin | Kotlin compiler | JVM-based; runs on JDK 25 |

## Compile helpers

Pre-configured wrappers that build with contest-appropriate flags so you don't have to
remember them. Each takes the source basename.

| Command | Runs |
|---------|------|
| `mygcc sol` | gcc `-std=gnu23 -Wall -O2 -static` → `sol.c` to `sol` |
| `mygpp sol` | g++ `-std=gnu++23 -Wall -O2 -static` → `sol.cpp` to `sol` |
| `mypython sol.py` | PyPy 3 interpreter |
| `myjavac Sol.java` | javac (JDK 25, UTF-8) |
| `mykotlinc Sol.kt` | kotlinc (JDK 25) → JVM classes in the current dir |

```console
$ mygpp solution      # compiles solution.cpp → ./solution
$ ./solution < in     # run it
```

## Editors & IDEs

Pick whatever you're fastest in — all are installed.

- **VS Code** — with C/C++ (plus CMake Tools), Python and Java extensions; build & debug
  tasks pre-wired for C/C++ (g++ `-std=gnu++23` / gcc `-std=gnu23`, gdb). AI/Copilot features,
  the welcome page and update prompts are switched off. The Vim extension is installed but
  off by default: run **Vim: Toggle Vim Mode** from the Command Palette
  (<kbd>Ctrl</kbd>+<kbd>Shift</kbd>+<kbd>P</kbd>) to turn it on.
- **Neovim** — language servers, treesitter highlighting and a file tree (see below).
- **Vim** (also `gvim`), **Emacs**, **nano**, **gedit**, **Geany**
- **JetBrains** — PyCharm (Python), IntelliJ IDEA (Java & Kotlin), CLion (C/C++)
- **Eclipse** and **NetBeans** (Java)
- **Code::Blocks** (C/C++)

## Editor plugins

These are the only plugins installed. You can't install or update extensions during the
contest.

### VS Code extensions

| Extension | ID | For |
|-----------|----|-----|
| C/C++ | `ms-vscode.cpptools` | C, C++: IntelliSense and gdb debugging |
| CMake Tools | `ms-vscode.cmake-tools` | C, C++ |
| Python | `ms-python.python` | Python |
| Pylance | `ms-python.vscode-pylance` | Python: language server |
| Python Debugger | `ms-python.debugpy` | Python |
| Language Support for Java | `redhat.java` | Java |
| Debugger for Java | `vscjava.vscode-java-debug` | Java |
| Test Runner for Java | `vscjava.vscode-java-test` | Java |
| Vim | `vscodevim.vim` | Off by default; turn on with **Vim: Toggle Vim Mode** |

There is no Kotlin extension for VS Code; use IntelliJ IDEA or Neovim for Kotlin.

### Neovim plugins

| Plugin | What it does |
|--------|--------------|
| LSP (`nvim-lspconfig`) | Language servers: `clangd` (C/C++), `pyright` (Python), `jdtls` (Java), `kotlin-language-server` (Kotlin) |
| `nvim-treesitter` | Syntax highlighting and indentation for C, C++, Python, Java and Kotlin |
| `neo-tree` | File tree |
| `which-key` | Pops up the available key bindings as you type |
| `nvim-web-devicons` | File-type icons |

The leader key is <kbd>Space</kbd>. Preset key bindings:

| Keys | Action |
|------|--------|
| <kbd>Space</kbd> <kbd>e</kbd> | Toggle the file tree |
| <kbd>g</kbd> <kbd>d</kbd> | Go to definition |
| <kbd>g</kbd> <kbd>r</kbd> | List references |
| <kbd>K</kbd> | Hover documentation |
| <kbd>Space</kbd> <kbd>r</kbd> <kbd>n</kbd> | Rename symbol |
| <kbd>Space</kbd> <kbd>c</kbd> <kbd>a</kbd> | Code action |
| <kbd>[</kbd> <kbd>d</kbd> / <kbd>]</kbd> <kbd>d</kbd> | Previous / next diagnostic |

### JetBrains IDEs

PyCharm, IntelliJ IDEA and CLion come with their standard bundled plugins plus IdeaVim.
IdeaVim is installed but off by default: enable it under **Settings → Plugins → Installed**
and restart the IDE. IntelliJ IDEA has JDK 25 preconfigured as the project SDK, so new Java
and Kotlin projects build straight away.

## Command-line tools

Debugging, profiling and the usual shell utilities:

`gdb` · `valgrind` · `strace` · `cmake` · `make` · `git` · `tmux` · `screen` ·
`shellcheck` · `btop` · `htop` · `iotop` · `ncdu` · `wget` · `curl` · `zip` / `unzip` / `7z` ·
`jq` · `bc` · `ctags` (Universal Ctags) · `killall` / `pstree` · moreutils (`sponge`, `ts`, …) ·
`mupdf` · `a2ps` / `enscript`

## Submitting solutions

The DOMjudge `submit` command-line tool is installed and pre-pointed at the contest
judge — no URL to configure.

```console
$ submit solution.cpp        # submit for the current problem
$ submit -p A solution.cpp   # submit explicitly for problem A
```

You can also submit from the DOMjudge web interface in Firefox: it is the browser's
homepage and the first bookmark on the toolbar.

## Printing

The contest printer, **printer**, is set up as the default printer. Print from any
application with <kbd>Ctrl</kbd>+<kbd>P</kbd>, or from the terminal:

```console
$ lp solution.cpp
```

## Extras

| | |
|---|---|
| Offline DevDocs | Full [DevDocs](https://devdocs.io/) mirror at `https://docs.gehack.nl` (also on the Firefox bookmarks toolbar) — no internet needed |
| Games | GNOME games (Sudoku, Mines, Mahjongg…), SuperTux, SuperTuxKart, Neverball, plus terminal classics |

## Good to know

- **No internet during the contest.** The machine can reach the judge, the DevDocs mirror
  and the printer; other machines on the contest network are blocked.
- **Firefox is locked down**: extensions cannot be installed and the homepage is fixed to
  the judge.
- **USB devices plugged in after the machine has started are blocked.** Ask a GEHACK
  volunteer if you need to connect something.
- **Power off, reboot and log out are disabled**, and USB drives are never mounted. Ask a
  GEHACK volunteer if your machine needs a restart.
- **WiFi and Bluetooth are disabled.**
- **Your screen and webcam are streamed** to the contest organisation.
- **Typing is counted, not recorded**: the machine counts how many keys you press per
  minute (never which keys, and never what you type) and sends only that number to the
  contest organisation.
- **Nix commands are disabled** for the contest account; everything you need is already
  installed.
