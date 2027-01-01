# CLAUDE.md

Personal NixOS configuration. See `README.md` for the machine and the
layout.

## Language

**Everything committed to this repository is written in English**, no matter
what language the conversation happens in:

- commit messages
- comments inside `.nix` files
- documentation, including this file

The user may write in German. The repository stays English.

## Commit messages

Follow the nixpkgs convention:

    <scope>: <imperative summary>

    <optional body explaining WHY, wrapped at 72 columns>

Rules:

- `<scope>` is lowercase and names the thing being changed: a program
  (`firefox`, `steam`), a file (`home`, `system`), or an area (`git`, `docs`).
- The summary is imperative mood and lowercase after the colon, with no
  trailing period — "add German language pack", not "Added a language pack."
- Keep the summary under ~60 characters.
- The body explains *why*; the diff already shows *what*.
- No attribution trailers. No `Co-Authored-By`, no tool signatures.

Examples:

    firefox: add German language pack
    steam: enable system module for 32-bit drivers
    home: move user packages out of configuration.nix

## Hard constraints

- **This repository is public.** Never commit secrets, tokens, or the user's
  work email address. The git identity here is `lucsoft <mail@lucsoft.de>`.
- `stateVersion` in both `home.nix` and `configuration.nix` is a
  compatibility marker, not a version to bump.

## Pins

No channels, no flakes. Multiple pins live in `npins/sources.json`:

- **`nixpkgs`** — `nixos-26.11`, pinned against `releases.nixos.org` rather
  than GitHub, so it is the Hydra-tested channel release and the tarball
  carries `.git-revision` / `.version-suffix`. That is why `system.nix` does
  not set `system.nixos.revision` by hand.
- **`home-manager`** — `release-26.11`. `programs.home-manager.path` in
  `home.nix` bakes the pin into the installed CLI, so `home-manager switch`
  uses it instead of a `nix-channel` copy.
- **`nixpkgs-unstable`** — Bottles only; the comment in `home.nix` says why
  and when it can go.
- **`nixpkgs-claude-code`** — Claude Code only: a fork branch of the open
  update PR NixOS/nixpkgs#605669, pinned to one commit and frozen, so
  `npins update` leaves it. Drop it once nixos-unstable carries that version.
- **`gnome-rounded-blur`** — the `gi://Blur` library blur-my-shell imports to
  round the corners of its blur; no channel carries it. Pinned to the release
  tag. `rounded-blur/default.nix` builds it against the pinned mutter. Upstream
  reads the API number from whichever `libmutter-*.pc` exists (18 up to mutter
  50, 51 from mutter 51), so only the rpath in `default.nix` names it.
- **`steamos-manager`** — Valve's own, from `gitlab.steamos.cloud`, and no
  channel carries it. It is the D-Bus API the Steam client probes to decide
  which power settings its Deck UI may show, which is the only way to get a
  TDP or GPU clock control there. Pinned to the release tag.
  `steamos-manager/default.nix` builds it; `steamos-manager/device.toml`
  describes this board, because upstream's own device table is handhelds only.
- **`rex`** — Rex, the terminal multiplexer, which no channel carries. The
  pin is upstream's own prebuilt-release flake, one tarball per release
  channel, this one `stable`, which moves only on a release (`snapshot`
  moves almost daily, and every move breaks the stored hash). Nothing treats it as a flake: `rex/default.nix`
  calls its `outputs` with the nixpkgs pinned above standing in for the flake
  input, so the binary is patchelfed against this nixpkgs and no lock file is
  read. The tarball carries a `sources.json` naming the Rex release and its
  checksum, so moving the pin is also what updates Rex. That takes
  `npins update --full rex`: the URL never changes, so a plain update
  reports "No Changes" and keeps the old hash, which stops matching the
  moment upstream publishes a new snapshot. Switch channels by re-adding the pin with
  `snapshot.tar.gz` instead, and set `"unpack": true` in the lock file,
  because `npins add url` writes `false`.
- **`ardia`** — the Ardia browser, which no channel carries. Upstream ships
  a flake, but nothing here uses it as one: the pin tracks the `main` branch,
  and `ardia/default.nix` calls the repo's own `packaging/nix/package.nix`
  with `packaging/nix/stable.json`. That file holds the stable version and
  hash and moves only when a stable release is published, so
  `npins update ardia` is the whole update. Not a release-tag pin: the tag predates the commit that
  advances `stable.json`, so it builds the previous release. The package
  builds from the official tarball (patchelf, no FHS env), ships the CLI as
  `ardia-cli`, and its launcher picks Wayland by itself.
- **`skwd-paper`** — skwd-paper, the Vulkan renderer wpebg draws Wallpaper
  Engine scenes with, which no channel carries. A release pin on
  `liixini/skwd-wall` with `pre_releases: true`, since every release so far
  is a beta. Like `ardia`, nothing builds from the pinned source:
  `wpebg/skwd-paper.nix` takes its `version` and downloads that release's
  prebuilt tarball, whose hash is a literal there, so after
  `npins update skwd-paper` the build fails once with the new hash. wpebg
  speaks skwd-paper's internal Plasma frame protocol
  (`wpebg/lib/src/wpebg-skwd.c`), so check a scene still draws after
  moving the pin.
- **`hyprglass`** — the Liquid Glass plugin of the Hyprland session, which no
  channel carries. `hyprland/hyprglass.nix` builds it against the pinned
  Hyprland, and a Hyprland plugin only loads into the exact version it was
  built for, so when a nixpkgs update moves Hyprland, check that upstream has
  a release for it.

`nix.nixPath` in `configuration.nix` aims `<nixpkgs>` at the same pin, because
that path is what standalone Home Manager builds against.

Moving a pin is `npins`, never a hand-edited rev or hash:

    npins update --dry-run   # what would move, nothing written
    npins update             # fetch new revs + hashes
    npins show               # where the pins stand right now
    npins update nixpkgs     # or move just one

`npins/default.nix` is generated — never edit it by hand. Same for
`hardware-configuration.nix`.

## Building and applying

Always evaluate first — never commit a change that has not been built:

    nixos-rebuild dry-build --file ~/nixcfg   # system side
    home-manager build && rm -rf result       # user side

Then apply. Neither half waits for the user. The user side needs no sudo at
all; the system side goes through `pkexec`, which polkit answers with a
password dialog on the machine's own screen — so build first, apply second,
no need to ask.

    home-manager switch                                # user side, no sudo
    pkexec /run/current-system/sw/bin/nixos-rebuild \
        switch --file /home/lucsoft/nixcfg             # system side

Both paths are spelled out because `pkexec` wants an absolute path to the
binary and sanitises the environment — `HOME` becomes root's, so `~/nixcfg`
would point somewhere else. Claude Code's auto mode blocks the call unless
`.claude/settings.local.json` allows it — and `.claude/` is gitignored, so
that rule is not part of this repo and has to be granted per machine.

Inside Claude Desktop `pkexec` fails with "must be setuid root": everything
the app spawns runs with `NoNewPrivs`, so the kernel ignores setuid. Ask
systemd over D-Bus instead — polkit still sees the caller's session and
shows the same password dialog:

    systemd-run --wait --pipe --collect --quiet \
        -p Environment=PATH=/run/current-system/sw/bin \
        /run/current-system/sw/bin/nixos-rebuild switch --file /home/lucsoft/nixcfg

Work happens directly on `main`, and committing and pushing there is part of
finishing a change rather than something to ask about each time.

A newly added GNOME Shell extension will not show up after a switch. The Shell
scans its extension directories once, at startup, and the one D-Bus method that
looks like it would help — `org.gnome.Shell.Extensions.ReloadExtension` —
answers `NotSupported: deprecated and does not work`. On Wayland there is no
way to restart the Shell either, so it takes a logout. Say so instead of
leaving it looking broken.

The same goes for `wpebg/lib`, the native part of the Wallpaper Engine
extension. Its `gi://WpeBg` typelib reaches the Shell through
`systemd.user.sessionVariables.GI_TYPELIB_PATH` in `home.nix`, which
environment.d reads at login. Its `meson.build` names `libmutter-51` so
the build fails when the required Mutter ABI is unavailable. The extension
declares supported Shell versions in `metadata.json`.

Hyprland is the second desktop, and GNOME stays the default. Liquid Greeter
offers both and remembers the last choice in
`/var/lib/liquid-greeter/session/last`. "Switch Desktop" (`switch-desktop`)
writes the other one there and logs out. A Hyprland that exits within 20 s
writes `default`, so GNOME is preselected again.
Its config is Lua (`hyprland/hyprland.lua`): Hyprland 0.57 dropped the old
format. Web wallpapers do not work there, only scenes and videos.
Title and window buttons are glass drawn by our own plugin,
`hyprland/controls/`, which also draws the shadow of floating windows. The glass
follows the system's `color-scheme`, light or dark, and so does the shell
(`shell/Appearance.qml`). The plugin also offers KDE's appmenu protocol, so
that programs hand over their File/Edit/View menus: `hyprland/app-menu.js` reads
them over D-Bus and the shell shows them next to the title, on Alt or hover. An
Electron program does that only if it finds `libdbusmenu-glib`. It uses
Hyprland's internal headers, so a nixpkgs update
that moves Hyprland can break its build.

`--file` matters: without it `nixos-rebuild` falls back to
`/etc/nixos/configuration.nix`, which is not this repo.

To see what a pin actually changed, before switching:

    nixos-rebuild build --file ~/nixcfg
    nix store diff-closures /run/current-system ./result

## Worth knowing

- **Missing CLI tools are one `nix run` away.** `gh`, `jq` and friends
  are not installed; run them ad hoc instead of working around them:

      nix run nixpkgs#gh -- api repos/owner/repo
      nix shell nixpkgs#gh nixpkgs#jq --command sh -c '…'

  `nix-command` and `flakes` are on system-wide for exactly this, and
  `configuration.nix` points the `nixpkgs` registry entry at the pin, so
  this is the same nixpkgs the system is built from. The repo itself
  still uses no flakes.

- **NixOS 26.11 reaches end of life on 2027-06-30.** The pins, both
  `stateVersion` markers and the Bottles workaround are all tied to that
  release.
- **A CachyOS-style tuning specialisation has already been tried** —
  sched_ext, ananicy, `preempt=full`. It lived in the tree briefly and was
  removed in the commit right after the one that added it, because the
  benchmarks came out inconclusive; that commit message carries the numbers.
  `git log --oneline --all -- performance.nix` finds it, and `git show` on
  that commit brings `performance.nix` and `bench.sh` back. Do not re-add any
  of it without new measurements.
