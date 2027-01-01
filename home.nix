{ config, lib, pkgs, ... }@args:

let
  sources = args.npinsSources or (import ./npins);

  # Same config as the main pkgs: bottles' FHS env pulls in lsfg-vk, which is
  # unfree, and a bare import would not see nixpkgs.config below. The platform
  # spelled out the long way because `inherit (pkgs) system` is what 26.05
  # warns about, and the `localSystem` the warning points at recurses here.
  unstable = import sources.nixpkgs-unstable {
    inherit (pkgs) config;
    inherit (pkgs.stdenv.hostPlatform) system;
  };

  # Starts a command in the `mullvad` group, so its traffic goes out through
  # NetBird's Mullvad exit node (the rules live in configuration.nix).
  # xdg-desktop-portal can't identify a process in another group (the kernel
  # denies it /proc/<pid>/root on the gid mismatch), so GUI apps under it
  # lose portal settings such as dark mode.
  mullvad = pkgs.writeShellScriptBin "mullvad" ''
    exec /run/wrappers/bin/sg mullvad -c "exec $(printf '%q ' "$@")"
  '';

  npins-ui = pkgs.callPackage ./npins-ui { };

  # blur-my-shell asks for `gi://Blur`
  rounded-blur = pkgs.callPackage ./rounded-blur {
    src = sources.gnome-rounded-blur;
  };

  # Wallpaper Engine video wallpapers, decoded in the Shell; `gi://WpeBg`.
  wpebg = pkgs.callPackage ./wpebg { skwdPin = sources.skwd-paper; };

  # The Hyprland session (hyprland/): its two plugins, and the scene
  # renderer behind wpebg, which draws there without the GNOME extension.
  hyprland-controls = pkgs.callPackage ./hyprland/controls { };
  hyprglass = pkgs.callPackage ./hyprland/hyprglass.nix { src = sources.hyprglass; };
  skwd-paper = pkgs.callPackage ./wpebg/skwd-paper.nix { skwdPin = sources.skwd-paper; };

  epic-games-launcher = pkgs.callPackage ./epic-games-launcher { };

  ardia = pkgs.callPackage ./ardia { ardiaPin = sources.ardia; };

  the-knife = pkgs.callPackage ./knife { src = sources.the-knife; };
  # AMD Radeon Developer Tool Suite: RGP for the .rgp captures of ~/xcl-nix/tools/frame-trace.sh
  rdts = pkgs.callPackage ./rdts { };
  topf = pkgs.callPackage ./topf { };
  talosctl = pkgs.callPackage ./talosctl { };
  # OpenAgents launcher + MCP server, instead of its curl | bash installer
  openagents = pkgs.callPackage ./openagents { endpoint = "https://agents.xcl.st"; };


  # claude-code from the open update PR NixOS/nixpkgs#605669, until it
  # reaches nixos-unstable. Drop this and use `unstable.claude-code` again.
  claude-code-src = import sources.nixpkgs-claude-code {
    inherit (pkgs) config;
    inherit (pkgs.stdenv.hostPlatform) system;
  };

  # The package's wrapper puts alsa-lib on LD_LIBRARY_PATH for voice input,
  # and every process Claude Code starts inherits it: Wine's sdl2-compat then
  # fails to load SDL3 and games lose the Steam controller. The line goes;
  # patchelf cannot add alsa-lib to the runpath instead, as the bun-compiled
  # binary then runs bare bun.
  claude-code = claude-code-src.claude-code.overrideAttrs (old: {
    postFixup = (old.postFixup or "") + ''
      sed -i '/LD_LIBRARY_PATH/d' $out/bin/claude
    '';
  });

  # Prebuilt, and its flake is the whole packaging, so this one is imported
  # rather than callPackage'd. rex/default.nix says why.
  rex = import ./rex {
    inherit (sources) nixpkgs;
    src = sources.rex;
  };

  # nixpkgs already puts fd and ripgrep on pi's PATH; python joins them,
  # because pi reaches for an interpreter often enough that it went hunting
  # for one through /nix/store instead of running it from nixpkgs.
  pi-coding-agent = pkgs.symlinkJoin {
    inherit (unstable.pi-coding-agent) name;
    paths = [ unstable.pi-coding-agent ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    # The package's own wrapper is bin/pi and keeps the program beside it as
    # bin/.pi-wrapped, which is the name wrapProgram would want here too.
    postBuild = ''
      rm $out/bin/pi
      makeWrapper ${unstable.pi-coding-agent}/bin/pi $out/bin/pi \
        --prefix PATH : ${lib.makeBinPath [ pkgs.python3 ]}
    '';
  };

  widevineHint = builtins.toJSON {
    Path = "${pkgs.widevine-cdm}/share/google/chrome/WidevineCdm";
  };

  mprisenceHost = builtins.toJSON {
    name = "mprisence.web.bridge";
    description = "mprisence - sends browser media to MPRIS";
    type = "stdio";
    path = "${pkgs.mprisence}/bin/mprisence";
    allowed_origins = [
      "chrome-extension://pnkkjbdopihogobhhjbgapbpfccinjjo/"
      "chrome-extension://pphdmbejbipjlocngoefnmjoijcbdejf/"
    ];
  };

  # Makes a switch visible to the session that is already running, instead of
  # at the next login.
  #
  # The session watches ~/.nix-profile/share/applications for new apps, but
  # inotify resolves that path once, when the watch is set up, down to the
  # store directory behind it. A switch swaps the profile symlink and leaves
  # that directory untouched, so no event ever arrives and GIO never re-reads
  # the path — measured, not assumed. ~/.local/share/applications is a real
  # directory that changes in place, so a link appearing there does fire.
  # Mirroring the profile's entries into it is what makes a new app show up
  # right away; equal file names mean equal desktop IDs, so nothing is listed
  # twice and window-to-app matching still works.
  #
  # Icons need the other half. They go stale the same way, and mirroring does
  # not help because GTK caches the theme as a whole rather than per file.
  # Renaming the theme and renaming it back is what makes every client drop
  # that cache; the cost is a brief flicker across the desktop.
  xdg-mirror = pkgs.writeShellScript "xdg-mirror" ''
    set -u
    profile="$HOME/.nix-profile/share/applications"
    mirror="$HOME/.local/share/applications"
    mkdir -p "$mirror"

    # A link that goes away and comes back is an app uninstalled and installed
    # again as far as the session is concerned: the Shell drops the object
    # that owns that app's open windows and builds a fresh one, and the dash
    # icon loses its running dot until the app is restarted. So the mirror is
    # never wiped and laid down again — an entry that is already right is left
    # alone, and only the difference is applied.

    # Pointing into the profile is the ownership mark. Nothing else in here
    # does, so this drops entries of uninstalled apps and only those.
    for link in "$mirror"/*.desktop; do
      [ -L "$link" ] || continue
      case "$(readlink "$link")" in "$profile"/*) ;; *) continue ;; esac
      [ -e "$profile/''${link##*/}" ] || rm "$link"
    done

    for entry in "$profile"/*.desktop; do
      [ -e "$entry" ] || continue
      name=''${entry##*/}
      # A name Home Manager writes itself wins. xdg.desktopEntries is there to
      # override the package's copy, not to be shadowed by it.
      [ -e "$mirror/$name" ] || [ -L "$mirror/$name" ] || \
        ln -s "$entry" "$mirror/$name"
    done

    ${pkgs.desktop-file-utils}/bin/update-desktop-database "$mirror"

    # No session bus, no session to tell.
    [ -n "''${DBUS_SESSION_BUS_ADDRESS:-}" ] || exit 0
    key="org.gnome.desktop.interface icon-theme"
    theme=$(${pkgs.glib}/bin/gsettings get $key)
    if [ "$theme" = "'hicolor'" ]; then other="'Adwaita'"; else other="'hicolor'"; fi
    ${pkgs.glib}/bin/gsettings set $key "$other"
    ${pkgs.glib}/bin/gsettings set $key "$theme"
  '';
in

{
  imports = [
    rex.homeManagerModules.default
    (import ./hyprland/home.nix { inherit lib pkgs hyprglass skwd-paper; controls = hyprland-controls; })
  ];

  home.username = "lucsoft";
  home.homeDirectory = "/home/lucsoft";

  programs.home-manager = {
    enable = true;
    path = "${sources.home-manager}";
  };

  nixpkgs.config.allowUnfree = true;

  home.packages = with pkgs; [
    mullvad

    # Apps
    vscode
    rdts
    discord
    # Electron finds the keyring by the desktop's name and does not know
    # Hyprland; Signal then refuses to open its database.
    (symlinkJoin {
      name = "signal-desktop";
      paths = [ signal-desktop ];
      nativeBuildInputs = [ makeWrapper ];
      # It loads libdbusmenu by name to hand its menu to hyprland/shell/AppMenu.qml.
      postBuild = ''
        wrapProgram $out/bin/signal-desktop --add-flags --password-store=gnome-libsecret \
          --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libdbusmenu ]}
      '';
    })
    unstable.gnome-secrets   # 26.11 ships pykcs11 1.5.18, which fails on Python 3.14
    ardia
    the-knife
    unstable.whisp   # 26.11 ships 1.6.1, older
    fractal
    epic-games-launcher
    resources
    gnome-boxes
    swtpm   # Boxes' session libvirtd looks for it on PATH, not the system one's

    # unstable until bottles v67 is stable
    (unstable.bottles.override {
      removeWarningPopup = true;
      # Adds "Import Lutris Installer…" to a bottle's Installers page, and keeps
      # GStreamer's plugin path, without which games find no MP3 decoder.
      bottles-unwrapped = unstable.bottles-unwrapped.overrideAttrs (old: {
        patches = old.patches ++ [
          ./bottles/lutris-import.patch
          ./bottles/system-gstreamer.patch
        ];
      });
      # extract needs innoextract for GOG setups (unar for the old ones, whose
      # .bin parts are RAR archives), unshield + p7zip for
      # InstallShield cabs on disc images; winetricks covers the
      # verbs Bottles has no dependency for.
      extraPkgs = pkgs: [ pkgs.innoextract pkgs.unar pkgs.unshield pkgs.p7zip pkgs.winetricks ];
    })

    (lutris.override {
      extraPkgs = pkgs: with pkgs; [
        gamescope
        mangohud
        gamemode

        vulkan-tools
        unshield p7zip # InstallShield cabs on disc images (gta4.yaml)
        unar           # old GOG setups with RAR .bin parts
      ];

      extraLibraries = pkgs: with pkgs; [ gamemode ];
    })

    mangohud   # gamescope --mangoapp looks for mangoapp on PATH

    # Nix tooling
    npins-ui
    npins
    nixd
    nixfmt

    # CLI
    btop
    fastfetch
    gh
    topf
    talosctl   # pinned to the Talos release the machines run
    sops   # topf decrypts SOPS-encrypted secrets and patches through it
    age
    claude-code   # from unstable: stable falls far behind upstream
    unstable.codex   # same reason as claude-code
    openagents   # agn; peers with agents.xcl.st, see openagents/default.nix
    pi-coding-agent
    mprisence

    # claude-code paste a screenshot
    wl-clipboard
  ];

  programs.gnome-shell = {
    enable = true;
    extensions = [
      { package = pkgs.gnomeExtensions.appindicator; }
      { package = pkgs.gnomeExtensions.just-perfection; }

      { package = pkgs.gnomeExtensions.blur-my-shell; }

      { package = pkgs.gnomeExtensions.dash-to-dock; }

      # A Wallpaper Engine video from the Steam Workshop.
      { package = wpebg; }

      { package = pkgs.gnomeExtensions.user-stylesheet-font; }

      # Unstable: 26.11 does not carry this extension.
      { package = unstable.gnomeExtensions.now-playing-card; }
    ];
  };

  # How the Shell is told where the Blur and WpeBg typelibs are.
  # gnome-shell is a systemd user unit, so environment.d reaches it, and its
  # wrapper prepends its own typelib path rather than replacing this one. Both
  # extensions import their library when they are enabled, so this only
  # takes effect after a logout.
  systemd.user.sessionVariables.GI_TYPELIB_PATH = lib.concatStringsSep ":" [
    "${rounded-blur}/lib/girepository-1.0"
    "${wpebg.girLib}/lib/girepository-1.0"
  ];

  # The stylesheet the extension above reads.
  xdg.configFile."gnome-shell/gnome-shell.css".source = ./gnome-shell.css;

  # NetBird's tray at login; the daemon is services.netbird in
  # configuration.nix, and the AppIndicator extension above is what puts the
  # icon in the top bar. The entry runs `netbird-ui` off PATH, which the
  # system module provides.
  xdg.autostart = {
    enable = true;
    entries = [ "${pkgs.netbird-ui}/share/applications/netbird.desktop" ];
  };

  # The tray writes its own autostart entry at every start, as a plain file,
  # which Home Manager would refuse to replace.
  xdg.configFile.autostart.force = true;


  # The OpenRouter key stays in the GNOME keyring, not in this public repo;
  # pi asks for it on every request. Store it once with
  # `secret-tool store --label="OpenRouter API key" service openrouter`.
  home.file.".pi/agent/models.json".text = builtins.toJSON {
    providers.openrouter.apiKey =
      "!${pkgs.libsecret}/bin/secret-tool lookup service openrouter";
  };

  dconf.settings."org/gnome/desktop/input-sources".sources = [
    (lib.hm.gvariant.mkTuple [ "xkb" "de+mac" ])
  ];


  systemd.user.services.npins-check = {
    Unit.Description = "Check whether the npins pins can move";
    Service = {
      Type = "oneshot";
      ExecStart = toString (pkgs.writeShellScript "npins-check" ''
        out=$(${npins-ui}/bin/npins-ui --check ${config.home.homeDirectory}/nixcfg)
        [ $? -eq 10 ] || exit 0
        ${pkgs.libnotify}/bin/notify-send \
          --app-name=Pins --icon=de.lucsoft.NpinsUi \
          "Updates available" "$out"
      '');
    };
  };

  systemd.user.timers.npins-check = {
    Unit.Description = "Check whether the npins pins can move";
    Timer = {
      OnStartupSec = "10m";
      OnUnitActiveSec = "6h";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };


  # XCL: weekly trim of caches and scratch older than 5 days.
  # Keeps game copies, git worktrees, frame traces and built exes.
  systemd.user.services.xcl-cache-trim = {
    Unit.Description = "Trim XCL shader cache, shader dumps, old test prefixes and build intermediates";
    Service = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
      ExecStart = toString (pkgs.writeShellScript "xcl-cache-trim" ''
        x=${config.home.homeDirectory}/.local/share/xcl/prefix/drive_c/users/${config.home.username}/AppData/Local/XCL
        [ -d "$x/dxil/translated" ] && find "$x/dxil/translated" -type f -mtime +5 -delete
        for l in "$x"/*/logs; do [ -d "$l" ] && find "$l" -type f -mtime +5 -delete; done
        q=/tmp/xclq
        [ -d "$q" ] || exit 0
        find "$q" -mindepth 1 -maxdepth 1 -type d -mtime +5 -iname '*prefix*' -exec rm -rf {} +
        find "$q" -mindepth 2 -maxdepth 4 -type d -path '*release*' \
          \( -name deps -o -name build -o -name incremental -o -name .fingerprint \) -print0 2>/dev/null |
        while IFS= read -r -d "" p; do
          top=$q/$(echo "''${p#$q/}" | cut -d/ -f1)
          [ -n "$(find "$top" -maxdepth 0 -mtime +5)" ] && rm -rf "$p"
        done
        exit 0
      '');
    };
  };

  systemd.user.timers.xcl-cache-trim = {
    Unit.Description = "Weekly XCL cache trim";
    Timer = {
      OnCalendar = "weekly";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };


  home.activation.syncXdgMirror =
    lib.hm.dag.entryAfter [ "linkGeneration" ] "run ${xdg-mirror}";

  # discord rpc
  xdg.configFile."mprisence/config.toml".text = ''
    allowed_players = ["soundcloud"]

    [web_player.soundcloud]
    status_display_type = "details"
  '';

  # The OpenAgents daemon: keeps this device online in the agents.xcl.st
  # workspace and runs the agents added for it there. Upstream's `agn autostart`
  # would write the same unit by hand, pointing at whatever store path ran it.
  # Linger (configuration.nix) starts it at boot. The pairing it needs is
  # state, not config: `agn device connect <code>` once, ~/.openagents/node.json.
  systemd.user.services.openagents = {
    Unit = {
      Description = "OpenAgents daemon (agents.xcl.st)";
      ConditionPathExists = "%h/.openagents/node.json";
    };
    Service = {
      ExecStart = "${openagents}/bin/agn up --foreground";
      Restart = "on-failure";
      RestartSec = 10;
      # The agents it starts (claude, codex, pi, ...) come from PATH.
      Environment = [
        "PATH=${config.home.profileDirectory}/bin:/etc/profiles/per-user/${config.home.username}/bin:/run/current-system/sw/bin"
      ];
    };
    Install.WantedBy = [ "default.target" ];
  };

  systemd.user.services.mprisence = {
    Unit = {
      Description = "Discord rich presence for MPRIS players";
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
      # The daemon reloads the config when it changes, but what changes here
      # is a symlink pointing somewhere else, which its watcher does not see.
      # Naming the store path in the unit makes the unit itself differ on
      # every edit, and Home Manager restarts units that differ.
      X-Restart-Triggers = [ "${config.xdg.configFile."mprisence/config.toml".source}" ];
    };
    Service = {
      ExecStart = "${pkgs.mprisence}/bin/mprisence";
      # Discord is usually not up yet at login, and the daemon exits when it
      # cannot reach it. Restarting is how it waits.
      Restart = "always";
      RestartSec = 10;
    };
    Install.WantedBy = [ "graphical-session.target" ];
  };

  # The native messaging host, pointing the browsers at the binary to speak
  # to. It goes in each profile directory — Ardia's name — not the
  # `chromium` that `mprisence web install` assumes; that command would also
  # bake in the store path of whichever mprisence ran it, so it would go
  # stale at the next update. Declared here it is rewritten on
  # every switch. The second origin is the extension's unlisted build,
  # carried along because upstream ships both IDs.
  home.file.".config/ardia/NativeMessagingHosts/mprisence.web.bridge.json".text =
    mprisenceHost;

  # Widevine, which the DRM-protected tracks on SoundCloud ask for. Ardia
  # ships the CDM as a component instead of bundling it, so dropping the
  # library beside the binary registers nothing — tried, measured. What the
  # browser does read at startup is the hint file its component updater would
  # have written, naming the directory the CDM sits in. That updater never
  # runs here, so the file is ours to write. Ardia rewrites it as a plain file
  # at start, which Home Manager refuses to clobber, hence `force`.
  home.file.".config/ardia/WidevineCdm/latest-component-updated-widevine-cdm" = {
    text = widevineHint;
    force = true;
  };

  # The multiplexer. Its server is a user service, not the system-wide one
  # the NixOS module runs under a `rex` account, so every session belongs to
  # this account and sees its environment. `users.users.lucsoft.linger` in
  # configuration.nix is what starts it at boot rather than at login.
  programs.rex.enable = true;
  services.rex.enable = true;

  # Reachable from the tailnet as https://rex.<tailnet>.ts.net. Rex runs the
  # Tailscale node inside the server, so the machine needs neither the daemon
  # nor the app. Enrolling it is a sign-in link that `rex server status`
  # prints once; no auth key, because the only place to keep one out of this
  # public repo and out of the store would be a secrets tool we don't have.
  # Only the account that enrolls the node may connect.
  services.rex.tailscale.enable = true;

  # The module puts Rex's ssh guard in ~/.ssh/config, and home-manager only
  # writes that file when this is on. Without the guard, ssh out of a Rex
  # terminal hands TERM=xterm-rex to hosts that have never heard of it.
  programs.ssh.enable = true;
  # …and nothing else: home-manager would otherwise write a `Host *` block
  # of its own defaults, which it has announced it will drop anyway.
  programs.ssh.enableDefaultConfig = false;

  programs.git = {
    enable = true;
    settings = {
      user.name = "lucsoft";
      user.email = "mail@lucsoft.de";
      init.defaultBranch = "main";
      pull.rebase = true;
      push.autoSetupRemote = true;   # `git push` on a new branch just works
      # HTTPS tokens (e.g. git.xcl.st) live in the GNOME keyring: asked
      # once, then remembered. gitFull ships the helper, plain git does not.
      credential.helper = "${pkgs.gitFull}/bin/git-credential-libsecret";
    };
  };

  programs.bash = {
    enable = true;
    shellAliases = {
      hm = "home-manager switch";
    };
  };

  # Resizing the window needs all three of these together: --xwayland-count 2
  # so gamescope reports the new size to Steam's X display at all, the patched
  # gamescope from configuration.nix, and the variable that arms the patch --
  # otherwise Steam asserts 1920x1080 back over every drag. With the patch, -W
  # and -H are only the size the window opens at: both Xwayland displays, the
  # one Steam draws on and the one games run on, follow the window from there,
  # at whatever refresh rate the monitor under it reports.
  # --force-grab-cursor locks the pointer, which Steam is special-cased out of.
  # -f opens that window fullscreen, and the patch is what carries the size
  # through: the Deck UI and the game both run at the full size of whichever
  # monitor the window lands on, rather than a 1920x1080 buffer stretched over
  # it. The keyboard is not grabbed, so Super still reaches the Shell.
  # --prefer-vk-device does not follow from the mutter tag in
  # configuration.nix: gamescope ignores the device the compositor renders on
  # and takes the first Vulkan one it enumerates, which here is the iGPU. The
  # session moving to the dGPU left Gaming Mode behind on RAPHAEL_MENDOCINO.
  # 1002:747e is the Navi 32.
  xdg.desktopEntries.steam-gamingmode = {
    name = "Steam Gaming Mode";
    genericName = "Steam Deck UI";
    comment = "Steam's gamepad UI, in a fullscreen gamescope window";
    exec = "env GAMESCOPE_IGNORE_STEAM_MODE_CONTROL=1 gamescope -W 1920 -H 1080 -f --prefer-vk-device 1002:747e --xwayland-count 2 --force-grab-cursor -e --mangoapp -- steam -steamos3 -steamdeck -gamepadui";
    icon = "steam";
    terminal = false;
    categories = [ "Game" ];
    settings.StartupWMClass = "gamescope";
  };

  xdg.mimeApps = {
    enable = true;
    defaultApplications = {
      "text/html" = "ardia.desktop";
      "x-scheme-handler/http" = "ardia.desktop";
      "x-scheme-handler/https" = "ardia.desktop";
      "x-scheme-handler/about" = "ardia.desktop";
      "x-scheme-handler/unknown" = "ardia.desktop";
      "x-scheme-handler/claude-cli" = "claude-code-url-handler.desktop";
    };
  };

  # default discord logo ugly
  xdg.dataFile."icons/hicolor/scalable/apps/discord.svg".source =
    ./icons/discord.svg;
  xdg.dataFile."icons/hicolor/256x256/apps/discord.svg".source =
    ./icons/discord.svg;

  home.sessionVariables = {
    EDITOR = "nano";
  };

  home.stateVersion = "26.05"; # first installed version
}
