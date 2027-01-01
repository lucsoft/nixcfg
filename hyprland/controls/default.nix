# Liquid Glass window controls: a title and three buttons on the top edge of
# every window that has no title bar of its own. Drawn inside the compositor,
# because the glass bends what is behind it. Floating windows get a shadow too.

{ lib, hyprlandPlugins, wayland-scanner, dconf, runtimeShell }:

hyprlandPlugins.mkHyprlandPlugin {
  pluginName = "glass-controls";
  version = "1.0";
  src = ./.;
  nativeBuildInputs = [ wayland-scanner ];

  buildPhase = ''
    runHook preBuild
    for shader in *.frag; do { echo 'R"glsl('; cat $shader; echo ')glsl"'; } > $shader.inc; done
    wayland-scanner server-header menu/appmenu.xml menu/appmenu-server.h
    wayland-scanner private-code menu/appmenu.xml menu/appmenu.c
    $CC -O2 -Wall -Wno-unused-parameter -shared -fPIC menu/*.c -o libglass-menu.so $(pkg-config --cflags --libs wayland-server)
    $CXX -std=c++2b -O2 -Wall -Wno-narrowing -shared -fPIC -fno-gnu-unique \
      -DSHELL='"${runtimeShell}"' -DDCONF='"${lib.getExe dconf}"' -DMENU="\"$out/lib/libglass-menu.so\"" *.cpp -o libglass-controls.so \
      $(pkg-config --cflags hyprland pixman-1 libdrm libinput libudev wayland-server xkbcommon)
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 -t $out/lib libglass-controls.so libglass-menu.so
    runHook postInstall
  '';

  meta = {
    description = "Liquid Glass window controls for Hyprland";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
