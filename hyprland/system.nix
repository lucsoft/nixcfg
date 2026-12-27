# The system half of the Hyprland session: compositor, lock screen and the
# entry in the greeter. home.nix here is the user half.

{ config, lib, options, pkgs, ... }:

let
  # Without the greeter, a display manager lists Hyprland by itself.
  hasGreeter = options.services ? liquidGreeter;

  # A Hyprland that dies right away preselects GNOME again.
  session = pkgs.writeShellScript "hyprland-session" ''
    printf '\033[?25l\033[2J\033[3J\033[H'
    export XDG_SESSION_TYPE=wayland
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
    started=$SECONDS
    ${pkgs.systemd}/bin/systemd-cat -t hyprland-session \
      ${lib.getExe pkgs.bash} -l -c 'exec ${lib.getExe config.programs.uwsm.package} start -F -- hyprland-uwsm.desktop'
    if [ $((SECONDS - started)) -lt 20 ]; then
      last=/var/lib/liquid-greeter/session/last
      echo default > $last.new && mv -f $last.new $last
    fi
  '';
in

{
  programs.hyprland = {
    enable = true;
    withUWSM = true;
  };
  security.pam.services.hyprlock = { };
  fonts.packages = [ pkgs.inter ];

  services = {
    # Hyprland takes the first card as its render GPU and splits AQ_DRM_DEVICES
    # at colons, so the by-path names cannot be used there.
    udev.extraRules = ''
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTRS{vendor}=="0x1002", ATTRS{device}=="0x747e", SYMLINK+="dri/dgpu"
      SUBSYSTEM=="drm", KERNEL=="card[0-9]*", ATTRS{vendor}=="0x1002", ATTRS{device}=="0x164e", SYMLINK+="dri/igpu"
    '';
  } // lib.optionalAttrs hasGreeter {
    liquidGreeter.sessions.hyprland = {
      name = "Hyprland";
      command = session;
    };
  };
}
