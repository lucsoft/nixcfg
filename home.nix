{ config, lib, pkgs, ... }:

let
  sources = import ./npins;

  # Same config as the main pkgs: bottles' FHS env pulls in lsfg-vk, which is
  # unfree, and a bare import would not see nixpkgs.config below. The platform
  # spelled out the long way because `inherit (pkgs) system` is what 26.05
  # warns about, and the `localSystem` the warning points at recurses here.
  unstable = import sources.nixpkgs-unstable {
    inherit (pkgs) config;
    inherit (pkgs.stdenv.hostPlatform) system;
  };

  npins-ui = pkgs.callPackage ./npins-ui { };

  # blur-my-shell asks for `gi://Blur`
  rounded-blur = pkgs.callPackage ./rounded-blur {
    src = sources.gnome-rounded-blur;
  };

  # Its own effect is native too, and extension.js asks for `gi://ShaderBg`.
  shaderbg = pkgs.callPackage ./shaderbg { };

  # Wallpaper Engine video wallpapers, decoded in the Shell; `gi://WpeBg`.
  wpebg = pkgs.callPackage ./wpebg { };

  helium = pkgs.callPackage "${sources.helium}/helium.nix" { };

  # No channel carries this. The open nixpkgs PR is one self-contained file,
  # so the pin is that branch and callPackage reaches into it — building the
  # package against the nixpkgs above, not the master the fork sits on. The
  # pin is frozen because that branch rebases onto master, and every rebase
  # would otherwise read as a pending update. Both go once the PR lands.
  claude-desktop = pkgs.callPackage
    "${sources.claude-desktop}/pkgs/by-name/cl/claude-desktop/package.nix" { };

  epic-games-launcher = pkgs.callPackage ./epic-games-launcher { };

  ardia = pkgs.callPackage ./ardia { ardiaPin = sources.ardia; };

  # Unstable, because it wants GTK 4.24 and libadwaita 1.10, newer than 26.05.
  markview = unstable.callPackage ./markview { src = sources.markview; };

  the-knife = pkgs.callPackage ./knife { };
  # AMD Radeon Developer Tool Suite: RGP for the .rgp captures of ~/xcl-nix/tools/frame-trace.sh
  rdts = pkgs.callPackage ./rdts { };
  topf = pkgs.callPackage ./topf { };
  talosctl = pkgs.callPackage ./talosctl { };

  # T3 Code calls its window com.t3tools.T3Code, while the package's
  # launcher expects "t3code", so GNOME showed the open window as a second,
  # unrelated app. Stable is stuck at 0.0.24, hence unstable.
  t3code = pkgs.symlinkJoin {
    inherit (unstable.t3code) name;
    paths = [ unstable.t3code ];
    postBuild = ''
      rm $out/share/applications/t3code.desktop
      sed 's/^StartupWMClass=.*/StartupWMClass=com.t3tools.T3Code/' \
        ${unstable.t3code}/share/applications/t3code.desktop \
        > $out/share/applications/t3code.desktop
    '';
  };

  # The package's wrapper puts alsa-lib on LD_LIBRARY_PATH for voice input,
  # and every process Claude Code starts inherits it: Wine's sdl2-compat then
  # fails to load SDL3 and games lose the Steam controller. The line goes;
  # patchelf cannot add alsa-lib to the runpath instead, as the bun-compiled
  # binary then runs bare bun.
  claude-code = unstable.claude-code.overrideAttrs (old: {
    postFixup = (old.postFixup or "") + ''
      sed -i '/LD_LIBRARY_PATH/d' $out/bin/claude
    '';
  });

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
  home.username = "lucsoft";
  home.homeDirectory = "/home/lucsoft";

  programs.home-manager = {
    enable = true;
    path = "${sources.home-manager}";
  };

  nixpkgs.config.allowUnfree = true;

  home.packages = with pkgs; [
    # Apps
    vscode
    rdts
    discord
    signal-desktop
    gnome-secrets
    helium
    ardia
    claude-desktop
    the-knife
    t3code
    markview
    epic-games-launcher
    resources
    gnome-boxes
    swtpm   # Boxes' session libvirtd looks for it on PATH, not the system one's

    # unstable until bottles v67 is stable
    (unstable.bottles.override {
      removeWarningPopup = true;
      # Adds "Import Lutris Installer…" to a bottle's Installers page.
      bottles-unwrapped = unstable.bottles-unwrapped.overrideAttrs (old: {
        patches = old.patches ++ [ ./bottles/lutris-import.patch ];
      });
      # extract needs innoextract for GOG setups; winetricks covers the
      # verbs Bottles has no dependency for.
      extraPkgs = pkgs: [ pkgs.innoextract pkgs.winetricks ];
    })

    (lutris.override {
      extraPkgs = pkgs: with pkgs; [
        gamescope
        mangohud
        gamemode

        vulkan-tools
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

      # A fragment shader as the desktop background, one per day out of
      # shaderbg/sources.nix. Local rather than from e.g.o because the only
      # GLSL wallpaper extension there stops at Shell 49.
      { package = shaderbg; }

      # A Wallpaper Engine video from the Steam Workshop. Its effect goes in
      # front of shaderbg's and steps aside while no item is chosen, so the
      # shader is what shows then.
      { package = wpebg; }

      { package = pkgs.gnomeExtensions.user-stylesheet-font; }

      # Unstable, because 26.05's extension snapshot predates it.
      { package = unstable.gnomeExtensions.now-playing-card; }
    ];
  };

  # How the Shell is told where the Blur, ShaderBg and WpeBg typelibs are.
  # gnome-shell is a systemd user unit, so environment.d reaches it, and its
  # wrapper prepends its own typelib path rather than replacing this one. All
  # three extensions import their library when they are enabled, so this only
  # takes effect after a logout.
  systemd.user.sessionVariables.GI_TYPELIB_PATH = lib.concatStringsSep ":" [
    "${rounded-blur}/lib/girepository-1.0"
    "${shaderbg.girLib}/lib/girepository-1.0"
    "${wpebg.girLib}/lib/girepository-1.0"
  ];

  # The stylesheet the extension above reads.
  xdg.configFile."gnome-shell/gnome-shell.css".source = ./gnome-shell.css;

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


  home.activation.syncXdgMirror =
    lib.hm.dag.entryAfter [ "linkGeneration" ] "run ${xdg-mirror}";

  # discord rpc
  xdg.configFile."mprisence/config.toml".text = ''
    allowed_players = ["soundcloud"]

    [web_player.soundcloud]
    status_display_type = "details"
  '';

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
  # to. It goes in each profile directory — Helium's application ID, Ardia's
  # name — not the `chromium` that `mprisence web install` assumes; that
  # command would also bake in the store path of whichever mprisence ran it,
  # so it would go stale at the next update. Declared here it is rewritten on
  # every switch. The second origin is the extension's unlisted build,
  # carried along because upstream ships both IDs.
  home.file.".config/net.imput.helium/NativeMessagingHosts/mprisence.web.bridge.json".text =
    mprisenceHost;
  home.file.".config/ardia/NativeMessagingHosts/mprisence.web.bridge.json".text =
    mprisenceHost;

  # Widevine, which the DRM-protected tracks on SoundCloud ask for. Helium
  # ships the CDM as a component instead of bundling it, so dropping the
  # library beside the binary registers nothing — tried, measured. What the
  # browser does read at startup is the hint file its component updater would
  # have written, naming the directory the CDM sits in. That updater never
  # runs here, so the file is ours to write.
  # Ardia is built on Helium's patches and reads the same hint.
  home.file.".config/net.imput.helium/WidevineCdm/latest-component-updated-widevine-cdm".text =
    widevineHint;
  home.file.".config/ardia/WidevineCdm/latest-component-updated-widevine-cdm".text =
    widevineHint;


  programs.git = {
    enable = true;
    settings = {
      user.name = "lucsoft";
      user.email = "mail@lucsoft.de";
      init.defaultBranch = "main";
      pull.rebase = true;
      push.autoSetupRemote = true;   # `git push` on a new branch just works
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
