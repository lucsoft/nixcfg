# The user half of the Hyprland session: config, shell, wallpaper, lock.
# Nothing here starts in GNOME; hyprland.lua starts the services.

{ lib, pkgs, controls, hyprglass, skwd-paper }:

let
  render-icons = pkgs.writeShellApplication {
    name = "glass-render-icons";
    runtimeInputs = [ pkgs.coreutils pkgs.librsvg ];
    text = builtins.readFile ./render-icons.sh;
  };

  app-menu = pkgs.writeShellApplication {
    name = "glass-app-menu";
    runtimeInputs = [ pkgs.gjs ];
    text = "exec gjs -m ${./app-menu.js}";
  };

  # Qt loads only compiled shaders.
  qml = pkgs.runCommand "glass-shell-qml" { nativeBuildInputs = [ pkgs.qt6.qtshadertools ]; } ''
    cp -r ${./shell} $out
    chmod +w $out
    for shader in $out/*.frag; do
      qsb --glsl "300 es,330" -o $shader.qsb $shader
    done
  '';

  shell = pkgs.writeShellApplication {
    name = "glass-shell";
    runtimeInputs = [ render-icons app-menu pkgs.hyprland pkgs.dconf pkgs.wl-clipboard pkgs.xdg-utils pkgs.adwaita-icon-theme ];
    text = ''
      export QT_QPA_PLATFORM=wayland
      export XDG_DATA_DIRS="''${XDG_DATA_DIRS:-}:${pkgs.adwaita-icon-theme}/share"
      exec ${lib.getExe pkgs.quickshell} -p ${qml} "$@"
    '';
  };

  wallpaper = pkgs.writeShellApplication {
    name = "glass-wallpaper";
    runtimeInputs = [ pkgs.coreutils pkgs.dconf pkgs.jq pkgs.libnotify skwd-paper ];
    text = builtins.readFile ./wallpaper.sh;
  };

  # Preselects the other desktop in the greeter and ends this one. A plain
  # display manager remembers the choice itself.
  switch-desktop = pkgs.writeShellApplication {
    name = "switch-desktop";
    text = ''
      last=/var/lib/liquid-greeter/session/last
      preselect() {
        [ -d "$(dirname "$last")" ] || return 0
        # The greeter owns the file it wrote, so replace it.
        echo "$1" > "$last.new"
        mv -f "$last.new" "$last"
      }
      if [ "''${XDG_CURRENT_DESKTOP:-}" = Hyprland ]; then
        preselect default
        exec uwsm stop
      fi
      preselect hyprland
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
    inherit controls hyprglass;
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
    # GNOME Settings reports "No Bluetooth Found" without it.
    glass-rfkill = service "Bluetooth and airplane mode for GNOME Settings" "${pkgs.gnome-settings-daemon}/libexec/gsd-rfkill";
  };

  xdg.dataFile."icons/hicolor/scalable/apps/switch-desktop.svg".source = ./switch-desktop.svg;
  xdg.desktopEntries.switch-desktop = {
    name = "Switch Desktop";
    comment = "Log out and use the other desktop, GNOME or Hyprland, from the next login on";
    exec = "switch-desktop";
    icon = "switch-desktop";
    categories = [ "System" ];
  };
}
