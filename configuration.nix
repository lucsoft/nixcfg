# The machine. Applied with `sudo nixos-rebuild switch --file ~/nixcfg`.

{ config, lib, pkgs, ... }:

let
  sources = import ./npins;

  steamos-manager = pkgs.callPackage ./steamos-manager {
    src = sources.steamos-manager;
    version = lib.removePrefix "v" sources.steamos-manager.version;
  };

  # --device-config, because upstream's DMI table is handhelds only
  steamos-manager-device = ./steamos-manager/device.toml;

  # mutter names a mode by its own refresh number — 3440x1440@144.001 — which
  # nothing can predict for a mode that comes out of an EDID we generated here,
  # so both halves read the ids back out of mutter at run time.
  #
  #   only <connector> <resolution> <scale>   that connector, by itself
  #   rest <connector>                        every other one, as mutter prefers
  #
  # `rest` is the undo, and it asks mutter rather than being told, so no monitor
  # this machine happens to own is named anywhere below. Sunshine's unit forces
  # PATH empty, hence the absolute paths.
  monitors = pkgs.writeShellScript "monitors" ''
    set -eu
    gmc=${pkgs.gnome-monitor-config}/bin/gnome-monitor-config
    awk=${pkgs.gawk}/bin/awk

    case "$1" in
    only)
      # the connector may be seconds old, and mutter learns of it over udev
      for _ in {1..50}; do
        mode=$("$gmc" list | "$awk" -v c="$2" -v r="$3" '
          /^Monitor \[/ { here = ($3 == c) }
          here && $1 ~ "^" r "@" && match($0, /\[id: [^]]*\]/) {
            print substr($0, RSTART + 6, RLENGTH - 8)
            exit
          }
        ')
        [ -z "$mode" ] || break
        ${pkgs.coreutils}/bin/sleep 0.1
      done
      [ -n "$mode" ] || { echo "monitors: no $3 mode on $2" >&2; exit 1; }
      exec "$gmc" set -L -M "$2" -m "$mode" -s "$4" -p
      ;;

    rest)
      # one tab-separated row per monitor: connector, preferred mode, the width
      # that mode covers once its preferred scale is applied, and that scale
      args=() x=0 primary=-p
      while IFS=$'\t' read -r connector mode width scale; do
        args+=(-L -x "$x" -M "$connector" -m "$mode" -s "$scale" $primary)
        x=$(( x + width ))
        primary=
      done < <("$gmc" list | "$awk" -v skip="$2" '
        /^Monitor \[/ { connector = $3; taken = (connector == skip) }
        !taken && /PREFERRED/ && match($0, /\[id: [^]]*\]/) {
          mode = substr($0, RSTART + 6, RLENGTH - 8)
          scale = match($0, /scale = [0-9.]+/) ? substr($0, RSTART + 8, RLENGTH - 8) : 1
          split($1, size, /[x@]/)
          printf "%s\t%s\t%d\t%s\n", connector, mode, int(size[1] / scale + 0.5), scale
          taken = 1
        }
      ')

      [ ''${#args[@]} -gt 0 ] || { echo "monitors: nothing left but $2" >&2; exit 1; }
      exec "$gmc" set "''${args[@]}"
      ;;
    esac
  '';

  # The connector the ghost is forced onto: a port of the dGPU that no cable
  # reaches, because forcing one takes it away from whatever is really plugged
  # in. The card's only HDMI is HDMI-A-1 and a real monitor hangs there now, so
  # this is a DisplayPort instead — forcing one works the same, even though DP
  # normally trains a link against a sink: the override EDID supplies the modes
  # and the atomic commit lands without a sink ever answering. DP-1 is the
  # other free one, should this port ever get a cable. Both halves below can
  # spell it the same way, which the HDMI name did not allow: mutter drops the
  # connector type's -A suffix and calls the kernel's HDMI-A-1 HDMI-1, while
  # for DisplayPort the two names already agree.
  ghost-connector = "DP-3";

  # The same forcing the kernel command line can do, done at run time instead.
  # A connector forced at boot is there for every session the machine ever
  # starts, the greeter's included — and the greeter will put the login prompt
  # on a screen that does not exist, which locks the machine. debugfs does the
  # forcing on demand, so the ghost is only up while a stream wants it.
  ghost-monitor = pkgs.writeShellScript "ghost-monitor" ''
    set -eu
    edid=${config.hardware.display.edid.packages}/lib/firmware/edid/MBP14_60.bin

    # the dri minor is whatever it is, and the connector directory has been
    # spelled both ways across kernels
    dir=
    for candidate in /sys/kernel/debug/dri/*/${ghost-connector} \
                     /sys/kernel/debug/dri/*/card*-${ghost-connector}; do
      if [ -e "$candidate/force" ]; then dir=$candidate; break; fi
    done
    [ -n "$dir" ] || { echo "ghost-monitor: no debugfs entry for ${ghost-connector}" >&2; exit 1; }

    case "$1" in
    up)
      ${pkgs.coreutils}/bin/cat "$edid" > "$dir/edid_override"
      echo on > "$dir/force"
      ;;
    down)
      # `reset` is compared against exactly five bytes and `force` reads into a
      # char[12] that must hold a terminator, so neither write may carry the
      # newline echo would add — `unspecified` is eleven characters exactly
      printf reset > "$dir/edid_override"
      printf unspecified > "$dir/force"
      ;;
    esac

    echo 1 > "$dir/trigger_hotplug"
  '';
in

{
  imports = [
    ./hardware-configuration.nix
    ./power.nix
    ./hyprland/system.nix
  ];

  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.linuxPackages_latest;

  boot.consoleLogLevel = 3;
  boot.kernelParams = [
    "quiet"
    "udev.log_level=3"
    "rd.udev.log_level=3"
    # amdgpu's default mask plus PP_OVERDRIVE_MASK — pp_od_clk_voltage, and so
    # the manual GPU clock, does not exist without it
    "amdgpu.ppfeaturemask=0xfff7ffff"
  ];
  # Wine 11 waits on events and semaphores through /dev/ntsync when it exists,
  # instead of a round trip to wineserver each time. Nothing loads the module on
  # its own, so without this every Wine/Proton title takes the slow path.
  boot.kernelModules = [ "ntsync" ];

  zramSwap = {
    enable = true;
    algorithm = "zstd";
    memoryPercent = 50;
    priority = 100;
  };

  # Backstop behind zram: a retail game under XCL commits ~28 GB while its world loads.
  swapDevices = [ { device = "/var/lib/swapfile"; size = 16 * 1024; } ];

  # With zram and the swapfile the kernel always finds something to swap, so
  # its own OOM killer never fires and the desktop just crawls; systemd-oomd
  # watches no slice here. earlyoom kills one process before RAM and swap run
  # out, Windows programs under Wine first (names are 15-char comm values).
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 5;
    freeSwapThreshold = 10;
    extraArgs = [
      "--prefer" "([.]exe|^wine.*|^xcl.*|^game_.*)$"
      "--avoid" "^([.]?gnome-shell.*|[.]?gnome-session.*|Xwayland|gdm.*|systemd.*|dbus.*|[.]claude-wrapped|electron|t3-resource-mon|sshd)$"
    ];
  };

  # sys calls i stole somewhere for gaming performance stuff

  boot.kernel.sysctl = {
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
    "vm.vfs_cache_pressure" = 50;

    "vm.dirty_bytes" = 268435456;
    "vm.dirty_background_bytes" = 67108864;

    "vm.watermark_scale_factor" = 125;
    "vm.watermark_boost_factor" = 0;

    "vm.max_map_count" = 2147483642;

    # perf stat -a and uncore PMUs (amd_iommu_0, for GPU DMA into system RAM) for the user:
    # ~/xcl-nix/tools/frame-trace.sh counts them; at 2 it silently gets none.
    "kernel.perf_event_paranoid" = -1;
  };

  networking.hostName = "nixos";
  networking.networkmanager.enable = true;

  # Off on purpose: LAN games find each other by broadcast on ever new ports.
  # Every listening service is reachable, also over the public IPv6 address
  # unless the router filters it. The port lists below only matter if this is
  # turned on again.
  networking.firewall.enable = false;

  # GTA IV LAN via XLiveLessNess (lutris-configs/gta4.yaml): 39000 = shared
  # lobby broadcast port, 39001+ = one port per running game instance.
  networking.firewall.allowedUDPPortRanges = [ { from = 39000; to = 39010; } ];

  networking.firewall.allowedTCPPorts = [ 3773 ];

  # The machine itself on the tailnet, beside the node Rex runs for its own
  # server. Enrolled by hand with `tailscale up` — an auth key would have
  # nowhere to live outside this public repo. The operator flag lets the
  # user run `tailscale` without root.
  services.tailscale = {
    enable = false;
    openFirewall = true;
    extraSetFlags = [ "--operator=lucsoft" ];
  };
  networking.firewall.trustedInterfaces = [ "tailscale0" ];

  # NetBird, the self-hosted successor to the tailnet above; the management
  # server runs in the cluster. Enrolled by hand with
  # `netbird up --management-url <server>` (or the tray's settings), which
  # the daemon remembers; the server's hostname stays out of this public
  # repo. "client" loosens reverse path filtering so an exit node can carry
  # the default route.
  services.netbird = {
    enable = true;
    useRoutingFeatures = "client";
  };

  # Opt-in exit node: the Mullvad exit node stays selected in NetBird, but
  # only sockets owned by the `mullvad` group (home.nix: `mullvad <cmd>`)
  # use it; everything else goes out directly. NetBird's rule 110 sends all
  # traffic to its table 7120, so three rules around it change that:
  #   107  NetBird's specific routes (domain networks like XCL) still apply
  #   108  anything not marked 0x6d76 takes the main table, i.e. direct
  #   111  marked traffic without an exit-node route is dropped, never direct
  # 0x1bd00 is NetBird's mark for its own WireGuard packets.
  users.groups.mullvad = { };

  # A service of its own, not networking.firewall.extraCommands: the firewall
  # is off, and without these rules the group's traffic would go out directly.
  systemd.services.mullvad-routing = {
    description = "Route the mullvad group through NetBird's exit node";
    wantedBy = [ "multi-user.target" ];
    before = [ "network-pre.target" ];
    wants = [ "network-pre.target" ];
    path = [ pkgs.iproute2 pkgs.iptables ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      for f in -4 -6; do
        for prio in 107 108 111; do ip $f rule del priority $prio 2>/dev/null || true; done
        ip $f rule add priority 107 not fwmark 0x1bd00 lookup 7120 suppress_prefixlength 0
        ip $f rule add priority 108 not fwmark 0x6d76 lookup main
        ip $f rule add priority 111 fwmark 0x6d76 unreachable
      done
      for ipt in iptables ip6tables; do
        # Only unmarked packets: WireGuard's encrypted packets still belong to
        # the sending socket, and re-marking them loops them into the tunnel.
        $ipt -w -t mangle -D OUTPUT -m owner --gid-owner mullvad -m mark --mark 0 -j MARK --set-mark 0x6d76 2>/dev/null || true
        $ipt -w -t mangle -A OUTPUT -m owner --gid-owner mullvad -m mark --mark 0 -j MARK --set-mark 0x6d76
        # The source address was picked before the mark rerouted the packet,
        # so it is still the LAN's; rewrite it to NetBird's.
        $ipt -w -t nat -D POSTROUTING -m owner --gid-owner mullvad -o wt0 -j MASQUERADE 2>/dev/null || true
        $ipt -w -t nat -A POSTROUTING -m owner --gid-owner mullvad -o wt0 -j MASQUERADE
      done
      # NetBird's resolver would forward the group's DNS directly; send it to
      # Mullvad's public DNS through the tunnel instead.
      for proto in udp tcp; do
        iptables -w -t nat -D OUTPUT -m owner --gid-owner mullvad -p $proto --dport 53 -j DNAT --to-destination 194.242.2.2 2>/dev/null || true
        iptables -w -t nat -A OUTPUT -m owner --gid-owner mullvad -p $proto --dport 53 -j DNAT --to-destination 194.242.2.2
      done
    '';
    preStop = ''
      for f in -4 -6; do
        for prio in 107 108 111; do ip $f rule del priority $prio 2>/dev/null || true; done
      done
      for ipt in iptables ip6tables; do
        $ipt -w -t mangle -D OUTPUT -m owner --gid-owner mullvad -m mark --mark 0 -j MARK --set-mark 0x6d76 2>/dev/null || true
        $ipt -w -t nat -D POSTROUTING -m owner --gid-owner mullvad -o wt0 -j MASQUERADE 2>/dev/null || true
      done
      for proto in udp tcp; do
        iptables -w -t nat -D OUTPUT -m owner --gid-owner mullvad -p $proto --dport 53 -j DNAT --to-destination 194.242.2.2 2>/dev/null || true
      done
    '';
  };

  # Keys only — there is no password worth brute-forcing a public port with.
  services.openssh = {
    enable = true;
    openFirewall = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PermitRootLogin = "no";
    };
  };

  time.timeZone = "Europe/Berlin";

  i18n.defaultLocale = "de_DE.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };

  services.displayManager.gdm.enable = true;
  services.desktopManager.gnome.enable = true;

  # mutter chooses its primary render GPU by boot_vga, and this board's BIOS
  # gives that flag to the Raphael iGPU, which has no cable on it at all. So
  # the session composited on the iGPU and handed the frames to the 7800 XT
  # only to scan them out: the iGPU pinned at 100% while the card that owns
  # the monitor idled. Everything downstream inherits that choice -- Xwayland,
  # Steam and gamescope's nested backend all follow the compositor's main
  # dmabuf device -- which is why Gaming Mode ran there too. This tag is
  # mutter's own override for it. Matched on the PCI id, because the card
  # number is whatever the kernel probed first.
  # (experiment, XCL) the desktop on the iGPU (0x164e) while the monitor hangs
  # off the board, so an amdgpu mode1 reset of the 7800 XT does not take the
  # session with it. Back to 0x747e when the cable goes back to the card.
  services.udev.extraRules = ''
    SUBSYSTEM=="drm", ENV{DEVTYPE}=="drm_minor", KERNEL=="card[0-9]*", \
      ATTRS{vendor}=="0x1002", ATTRS{device}=="0x164e", \
      TAG+="mutter-device-preferred-primary"

    # With no display on it the idle 7800 XT drops into runtime suspend, and
    # once its SMU never answered the resume: dead until a power cycle.
    SUBSYSTEM=="pci", ATTR{vendor}=="0x1002", ATTR{device}=="0x747e", \
      ATTR{power/control}="on"
    # The card's HDMI audio function and its two PCIe switch ports too: on
    # 2026-11-24 the card fell off the bus right after 03:00.1 failed to wake
    # from D3hot.
    SUBSYSTEM=="pci", ATTR{vendor}=="0x1002", \
      ATTR{device}=="0xab30|0x1478|0x1479", ATTR{power/control}="on"
  '';

  # Seat-user access to ESP32 serial ports (Espressif USB-JTAG, WCH CH343)
  # for esptool/ESPHome. A package rather than extraRules, because uaccess
  # must be tagged before 73-seat-late and extraRules lands in 99-local.
  services.udev.packages = [
    (pkgs.writeTextDir "lib/udev/rules.d/70-esp-serial.rules" ''
      SUBSYSTEM=="tty", ATTRS{idVendor}=="303a", TAG+="uaccess"
      SUBSYSTEM=="tty", ATTRS{idVendor}=="1a86", ATTRS{idProduct}=="55d3", TAG+="uaccess"
    '')
  ];

  services.xserver.xkb.layout = "de";
  services.xserver.xkb.variant = "mac";
  console.keyMap = "de-latin1";

  # GNOME Web. Ardia is the browser here — see xdg.mimeApps in home.nix.
  environment.gnome.excludePackages = [ pkgs.epiphany ];

  fonts.packages = [ pkgs.twitter-color-emoji ];

  # Twemoji better
  fonts.fontconfig.defaultFonts.emoji = [ "Twitter Color Emoji" ];

  # Some websites where ugly
  fonts.fontconfig.localConf = ''
    <?xml version="1.0"?>
    <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
    <fontconfig>
      <alias binding="same">
        <family>Segoe UI</family>
        <prefer><family>Adwaita Sans</family></prefer>
      </alias>
      <alias binding="same">
        <family>Noto Sans</family>
        <prefer><family>Adwaita Sans</family></prefer>
      </alias>
    </fontconfig>
  '';

  services.printing.enable = true;

  services.pulseaudio.enable = false;
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  users.users."lucsoft" = {
    isNormalUser = true;
    description = "lucsoft";
    # The Rex server is a user service, and without lingering the user
    # manager only starts at login and stops at logout, which would end
    # every session. With it, systemd starts the manager at boot.
    linger = true;
    # input/uinput for Sunshine
    extraGroups = [ "networkmanager" "wheel" "input" "uinput" "libvirtd" "mullvad" ];
    openssh.authorizedKeys.keys = [
      # ~/.ssh/id_ed25519.pub on this machine
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDQjtXFsbUxTkLB2H7sE+F6J2ZYbOmQORkk0Za0Gf7Uk mail@lucsoft.de"
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIJWMrv1BL5cTjJsT1fukAYEuq4DQMcN5/i++OKUIMGID lucsoft@laptop"
    ];
  };

  programs.steam = {
    enable = true;
    remotePlay.openFirewall = true;
    localNetworkGameTransfers.openFirewall = true;
    extest.enable = true;   # Steam Input on Wayland
  };

  programs.gamemode.enable = true;
  programs.gamescope.enable = true;
  # KVM for GNOME Boxes. The module puts qemu on PATH and links its OVMF
  # descriptors where libvirt looks, which is what makes UEFI guests work.
  virtualisation.libvirtd = {
    enable = true;
    qemu.package = pkgs.qemu_kvm;   # host architecture only
    qemu.swtpm.enable = true;       # TPM for Windows 11 guests (system VMs)
  };
  virtualisation.spiceUSBRedirection.enable = true;

  # Patched so Steam cannot take the resolution back; see the patch header
  # and the Gaming Mode entry in home.nix, which sets the variable.
  programs.gamescope.package = pkgs.gamescope.overrideAttrs (o: {
    patches = (o.patches or [ ]) ++ [ ./gamescope/ignore-steam-mode-control.patch ];
  });

  systemd.services.steamos-manager = {
    description = "SteamOS Manager, privileged half";
    wantedBy = [ "multi-user.target" ];
    environment.RUST_LOG = "info";
    serviceConfig = {
      Type = "notify-reload";
      ExecStart = "${steamos-manager}/lib/steamos-manager -r --device-config ${steamos-manager-device}";
      Restart = "on-failure";
      RestartSec = 1;
    };
  };

  # exits 1 while the root half is not on the bus yet, so widen the window
  systemd.user.services.steamos-manager = {
    description = "SteamOS Manager, session half";
    wantedBy = [ "graphical-session.target" ];
    partOf = [ "graphical-session.target" ];
    environment.RUST_LOG = "info";
    startLimitIntervalSec = 120;
    startLimitBurst = 5;
    serviceConfig = {
      Type = "notify-reload";
      ExecStart = "${steamos-manager}/lib/steamos-manager --device-config ${steamos-manager-device}";
      Restart = "on-failure";
      RestartSec = 1;
    };
  };

  services.dbus.packages = [ steamos-manager ];
  environment.systemPackages = [ steamos-manager ];

  # The mode list of a monitor that is not there, so Moonlight can stream the
  # MacBook Pro 14"'s own 3024x1964: no panel here offers anything near it,
  # and mutter only ever hands out what a panel reports. Nothing here reaches
  # a connector by itself — `ghost-monitor` hands this file to debugfs when a
  # stream starts. Reduced blanking because there is no sink to negotiate with
  # and 386 MHz of pixel clock is a far easier sell than plain CVT's 508;
  # `cvt -r 3024 1964 60` prints this line. 120 Hz would want 794 MHz, which
  # is past HDMI TMDS and needs an EDID advertising FRL, so this one is 60 Hz.
  # edid-generator refuses a modeline whose aspect it cannot name, and 3024:1964
  # is none of the four it knows, so say 16:10 — the field only feeds the
  # standard-timing descriptors, not the detailed timing that matters. dpi is
  # the 14" panel's real 254, which is what makes mutter offer scale 2 at all.
  hardware.display.edid.modelines."MBP14_60" =
    "385.75  3024 3072 3104 3184  1964 1967 1977 2020 "
    + "+hsync -vsync ratio=16:10 dpi=254";

  systemd.services.ghost-monitor = {
    description = "A monitor that is not there, for as long as a stream wants it";
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${ghost-monitor} up";
      ExecStop = "${ghost-monitor} down";
    };
  };

  # A full amdgpu reset of the RX 7800 XT alone (the desktop runs on the iGPU). After an XCL GPU
  # hang the ring reset sometimes leaves a wave running: the card stays 100 % busy with no
  # process until suspend/resume. ~/xcl-nix/tools/gpu-queue.sh starts this when it sees that.
  systemd.services.amdgpu-recover = {
    description = "Reset the RX 7800 XT (amdgpu_gpu_recover)";
    serviceConfig.Type = "oneshot";
    script = ''
      pci=0000:03:00.0
      for d in /sys/kernel/debug/dri/*/; do
        if grep -q "dev=$pci" "$d/name" 2>/dev/null; then
          echo "resetting $pci ($d)"
          cat "$d/amdgpu_gpu_recover"
          exit 0
        fi
      done
      echo "no debugfs dri node for $pci" >&2
      exit 1
    '';
  };

  # Sunshine's prep-cmd runs as whoever is logged in, and debugfs is root's
  security.polkit.extraConfig = ''
    polkit.addRule(function (action, subject) {
      if (action.id == "org.freedesktop.systemd1.manage-units"
          && (action.lookup("unit") == "ghost-monitor.service"
              || action.lookup("unit") == "amdgpu-recover.service")
          && subject.isInGroup("wheel"))
        return polkit.Result.YES;
    });
  '';

  services.sunshine = {
    enable = true;
    openFirewall = true;
    capSysAdmin = true;

    # Naming the apps here takes them away from the web UI, which only ever
    # held Sunshine's own defaults — the first and last entries are those.
    applications = {
      env.PATH = "/run/current-system/sw/bin:$(HOME)/.local/bin";
      apps = [
        {
          name = "Desktop";
          image-path = "desktop.png";
        }
        {
          # 3024x1964 is the 14" panel and scale 2 the 1512x982 macOS draws it
          # at, so the stream lands pixel for pixel. Only the ghost is named,
          # so the real monitors go dark until `undo` brings them back — and
          # stay dark if Sunshine dies mid-stream, where ssh is the way back.
          name = "MacBook Desktop";
          image-path = "desktop.png";
          # Sunshine runs the undos in reverse, so the ghost is raised before
          # the session moves onto it and dropped after it has moved back off.
          prep-cmd = [
            {
              do = "${config.systemd.package}/bin/systemctl start ghost-monitor.service";
              undo = "${config.systemd.package}/bin/systemctl stop ghost-monitor.service";
            }
            {
              do = "${monitors} only ${ghost-connector} 3024x1964 2";
              undo = "${monitors} rest ${ghost-connector}";
            }
          ];
        }
        {
          name = "Steam Big Picture";
          image-path = "steam.png";
          detached = [ "setsid steam steam://open/bigpicture" ];
          prep-cmd = [
            {
              do = "";
              undo = "setsid steam steam://close/bigpicture";
            }
          ];
        }
      ];
    };
  };

  environment.etc."claude-code/managed-settings.json".text = builtins.toJSON {
    disableArtifact = true;

    attribution = {
      commit = "";
      sessionUrl = false;
    };
  };

  nixpkgs.config.allowUnfree = true;

  nix.nixPath = [ "nixpkgs=${sources.nixpkgs}" ];

  # For ad hoc `nix run` / `nix shell`; this repo itself stays flake-free.
  # The registry entry points `nixpkgs#` at the pin instead of unstable.
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.registry.nixpkgs.to = {
    type = "path";
    path = sources.nixpkgs;
  };

  # Andromeda is packaged in lucsoft/andromeda-nix, whose CI pushes here.
  # Without it the runtime is a 20 minute Rust build.
  nix.settings = {
    substituters = [ "https://andromeda-nix.cachix.org" ];
    trusted-public-keys = [
      "andromeda-nix.cachix.org-1:DEWHc3Ls1TK60gCMDnztXLcd5vE45As8QMP8Ro/cbaE="
    ];
  };

  system.stateVersion = "26.05"; # first installed version
}
