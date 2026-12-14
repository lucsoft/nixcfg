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

- **`nixpkgs`** — `nixos-26.05`, pinned against `releases.nixos.org` rather
  than GitHub, so it is the Hydra-tested channel release and the tarball
  carries `.git-revision` / `.version-suffix`. That is why `system.nix` does
  not set `system.nixos.revision` by hand.
- **`home-manager`** — `release-26.05`. `programs.home-manager.path` in
  `home.nix` bakes the pin into the installed CLI, so `home-manager switch`
  uses it instead of a `nix-channel` copy.
- **`nixpkgs-unstable`** — Bottles only; the comment in `home.nix` says why
  and when it can go.
- **`helium`** — `oxcl/nix-flake-helium-browser`, a third party's packaging of
  the Helium browser, which no channel carries. It is a flake, but nothing
  here treats it as one: `home.nix` calls its `helium.nix` through
  `callPackage`, which is all its `flake.nix` does too, so the package builds
  against the nixpkgs pinned above rather than the unstable its `flake.lock`
  names. Pinned to `main`, because the repo cuts no releases. The browser
  version is a literal inside `helium.nix`, so `npins update helium` is also
  what updates the browser.
- **`gnome-rounded-blur`** — the `gi://Blur` library blur-my-shell imports to
  round the corners of its blur; no channel carries it. Pinned to the release
  tag. `rounded-blur/default.nix` builds it against the pinned mutter, and
  `meson.build` names `libmutter-18` literally — that is mutter 50's ABI, so
  a mutter bump fails to configure here until upstream moves the number.
- **`steamos-manager`** — Valve's own, from `gitlab.steamos.cloud`, and no
  channel carries it. It is the D-Bus API the Steam client probes to decide
  which power settings its Deck UI may show, which is the only way to get a
  TDP or GPU clock control there. Pinned to the release tag.
  `steamos-manager/default.nix` builds it; `steamos-manager/device.toml`
  describes this board, because upstream's own device table is handhelds only.
- **`claude-desktop`** — `minegameYTB/nixpkgs`, the branch behind the open
  nixpkgs PR #537215, which is the only packaging of Anthropic's official
  Linux build that handles Cowork. Nothing imports that fork as a nixpkgs;
  `home.nix` just `callPackage`s the one file the PR adds,
  `pkgs/by-name/cl/claude-desktop/package.nix`, so the app builds against
  the nixpkgs pinned above. Added `--frozen`, because the branch rebases
  onto master and `npins update` would otherwise report a move whenever it
  does — bump it with `npins update claude-desktop` when the PR itself
  moves. The `.deb` version and hash are literals inside `package.nix`, so
  that is also what updates the app. Drop the pin and take `claude-desktop`
  from nixpkgs once the PR lands.
- **`ardia`** — the Ardia browser, which no channel carries. It tracks the
  stable channel: a release pin with `pre_releases: false`, so the nightlies
  (`-nightly.N` tags) are skipped. Nothing builds from the pinned source;
  `ardia/default.nix` takes only its `version` and downloads that release's
  AppImage. The AppImage hash is a literal there, so after
  `npins update ardia` the build fails once with the new hash — paste it in.
  Check the CLI tarball inside the AppImage still works too: it changed
  from Python to a Bun executable in 0.2.51, and patchelf breaks those.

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

The same goes for `shaderbg/lib`, the C half of shaderbg that the extension
imports as `gi://ShaderBg`. It reaches the Shell through
`systemd.user.sessionVariables.GI_TYPELIB_PATH` in `home.nix`, which
environment.d only re-reads at login, so a rebuilt typelib needs a logout too.
Its `meson.build` names `libmutter-18` literally, exactly as `rounded-blur`
does, so a mutter bump fails to configure rather than building something the
Shell would refuse to load.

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

- **NixOS 26.05 reaches end of life on 2026-12-31.** The pins, both
  `stateVersion` markers and the Bottles workaround are all tied to that
  release.
- **A CachyOS-style tuning specialisation has already been tried** —
  sched_ext, ananicy, `preempt=full`. It lived in the tree briefly and was
  removed in the commit right after the one that added it, because the
  benchmarks came out inconclusive; that commit message carries the numbers.
  `git log --oneline --all -- performance.nix` finds it, and `git show` on
  that commit brings `performance.nix` and `bench.sh` back. Do not re-add any
  of it without new measurements.
