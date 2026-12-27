# The user half of the Hyprland session: config, shell, wallpaper, lock.
# Nothing here starts in GNOME; hyprland.lua starts the services.

{ lib, pkgs, hyprglass, skwd-paper }:

let
  render-icons = pkgs.writeShellApplication {
    name = "glass-render-icons";
    runtimeInputs = [ pkgs.coreutils pkgs.librsvg ];
    text = builtins.readFile ./render-icons.sh;
  };

  shell = pkgs.writeShellApplication {
    name = "glass-shell";
    runtimeInputs = [ render-icons pkgs.dconf pkgs.wl-clipboard pkgs.xdg-utils pkgs.adwaita-icon-theme ];
    text = ''
      export QT_QPA_PLATFORM=wayland
      export XDG_DATA_DIRS="''${XDG_DATA_DIRS:-}:${pkgs.adwaita-icon-theme}/share"
      exec ${lib.getExe pkgs.quickshell} -p ${./shell} "$@"
    '';
  };

  wallpaper = pkgs.writeShellApplication {
    name = "glass-wallpaper";
    runtimeInputs = [ pkgs.coreutils pkgs.dconf pkgs.libnotify skwd-paper ];
    text = builtins.readFile ./wallpaper.sh;
  };

  # Picks the desktop for the next login and ends this one.
  switch-desktop = pkgs.writeShellApplication {
    name = "switch-desktop";
    text = ''
      choice=''${XDG_STATE_HOME:-$HOME/.local/state}/desktop-session
      mkdir -p "$(dirname "$choice")"
      if [ "''${XDG_CURRENT_DESKTOP:-}" = Hyprland ]; then
        echo gnome > "$choice"
        exec uwsm stop
      fi
      echo hyprland > "$choice"
      exec gnome-session-quit --logout
    '';
  };

  service = description: exec: {
    Unit = {
      Description = description;
      PartOf = [ "graphical-session.target" ];
      After = [ "graphical-session.target" ];
    };
    Service = {
      ExecStart = exec;
      Restart = "on-failure";
      RestartSec = 1;
    };
  };
in

{
  home.packages = with pkgs; [ hyprlock hypridle grimblast playerctl switch-desktop ];

  xdg.configFile."hypr/hyprland.lua".source = pkgs.replaceVars ./hyprland.lua {
    inherit hyprglass;
    wallpaper = "${skwd-paper}/bin/skwd-paper-v2";
    # wpctl's own spelling, not ours to fill in
    DEFAULT_AUDIO_SINK = null;
  };
  xdg.configFile."hypr/hyprlock.conf".source = ./hyprlock.conf;
  # Full paths: the service has no PATH of its own to rely on.
  xdg.configFile."hypr/hypridle.conf".text = ''
    general {
      lock_cmd = ${pkgs.procps}/bin/pidof hyprlock || ${lib.getExe pkgs.hyprlock}
      before_sleep_cmd = ${pkgs.systemd}/bin/loginctl lock-session
      after_sleep_cmd = ${pkgs.hyprland}/bin/hyprctl dispatch 'hl.dsp.dpms({ action = "on" })'
    }
  '';

  # The links exist only with system.nix's udev rules; see there.
  xdg.configFile."uwsm/env-hyprland".text = ''
    if [ -e /dev/dri/dgpu ]; then
      export AQ_DRM_DEVICES=/dev/dri/dgpu:/dev/dri/igpu
    fi
  '';

  systemd.user.services = {
    glass-shell = service "Menu bar, overview, Launchpad and Spotlight" (lib.getExe shell);
    glass-wallpaper = service "Wallpaper Engine wallpaper for Hyprland" (lib.getExe wallpaper);
    glass-idle = service "Locks the Hyprland session" (lib.getExe pkgs.hypridle);
    glass-polkit = service "Password dialogs for Hyprland" "${pkgs.hyprpolkitagent}/libexec/hyprpolkitagent";
  };

  xdg.desktopEntries.switch-desktop = {
    name = "Switch Desktop";
    comment = "Log out and use the other desktop, GNOME or Hyprland, from the next login on";
    exec = "switch-desktop";
    icon = "preferences-desktop-display";
    categories = [ "System" ];
  };
}
