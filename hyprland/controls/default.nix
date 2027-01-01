# Liquid Glass window controls: a title and three buttons on the top edge of
# every window that has no title bar of its own. Drawn inside the compositor,
# because the glass bends what is behind it.

{ lib, hyprlandPlugins }:

hyprlandPlugins.mkHyprlandPlugin {
  pluginName = "glass-controls";
  version = "1.0";
  src = ./.;

  buildPhase = ''
    runHook preBuild
    { echo 'R"glsl('; cat glass.frag; echo ')glsl"'; } > glass.frag.inc
    $CXX -std=c++2b -O2 -Wall -Wno-narrowing -shared -fPIC -fno-gnu-unique *.cpp -o libglass-controls.so \
      $(pkg-config --cflags hyprland pixman-1 libdrm libinput libudev wayland-server xkbcommon)
    runHook postBuild
  '';
  installPhase = ''
    runHook preInstall
    install -Dm755 libglass-controls.so $out/lib/libglass-controls.so
    runHook postInstall
  '';

  meta = {
    description = "Liquid Glass window controls for Hyprland";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
