# Liquid Glass for windows and layer surfaces. A plugin runs inside the
# compositor and is built against its exact version, so the pin has to stay on
# a release for the Hyprland in nixpkgs (branches are named hyprland-0.57).

{ lib, hyprlandPlugins, wayland-scanner, src }:

hyprlandPlugins.mkHyprlandPlugin {
  pluginName = "hyprglass";
  version = lib.removePrefix "v" src.version;
  inherit src;

  nativeBuildInputs = [ wayland-scanner ];
  makeFlags = [ "HYPRGLASS_VERSION=${lib.removePrefix "v" src.version}" ];
  enableParallelBuilding = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 hyprglass.so $out/lib/libhyprglass.so
    runHook postInstall
  '';

  meta = {
    description = "Liquid Glass effect for Hyprland";
    homepage = "https://github.com/hyprnux/hyprglass";
    license = lib.licenses.bsd3;
    platforms = lib.platforms.linux;
  };
}
