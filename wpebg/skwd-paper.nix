{ lib
, skwdPin
, stdenvNoCC
, stdenv
, fetchurl
, autoPatchelfHook
, alsa-lib
, dav1d
, libdrm
, libglvnd
, libpulseaudio
, libva-minimal
, libxkbcommon
, libyuv
, shaderc
, vulkan-loader
, wayland
, zlib
}:

# skwd-paper renders Wallpaper Engine scenes with Vulkan. No channel carries
# it, and upstream's own flake ships its prebuilt release tarball patched
# against an older nixpkgs, whose glibc cannot load this system's Mesa. So
# the same tarball, patched against the pinned nixpkgs. The `skwd-paper` pin
# names the release; `npins update skwd-paper` moves it, and the hash below
# follows by hand (the build fails with the right one).
let
  version = lib.removePrefix "v" skwdPin.version;
  runtime = [ libglvnd libxkbcommon vulkan-loader wayland ];
in

stdenvNoCC.mkDerivation {
  pname = "skwd-paper";
  inherit version;

  src = fetchurl {
    url = "https://github.com/liixini/skwd-wall/releases/download/v${version}/skwd-paper-nixos-x86_64-${version}.tar.gz";
    hash = "sha256-FOwK6x+BkfPu5MYcULaUnJY2k6mF3K+6wPPPpJjfd+w=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [
    alsa-lib
    dav1d
    libdrm
    libpulseaudio
    libva-minimal
    libyuv
    shaderc
    stdenv.cc.cc.lib
    zlib
  ] ++ runtime;

  # dlopened, so autoPatchelf cannot see them.
  runtimeDependencies = runtime;

  unpackPhase = ''
    mkdir package
    tar -xf "$src" -C package
  '';

  installPhase = ''
    mkdir -p "$out"
    cp -a package/usr/. "$out/"
    chmod -R u+w "$out"
  '';

  # Upstream's rpaths point at its own nixpkgs.
  preFixup = ''
    while IFS= read -r -d "" file; do
      if isELF "$file"; then
        patchelf --remove-rpath "$file"
      fi
    done < <(find "$out" -type f -print0)
  '';

  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  doInstallCheck = true;
  installCheckPhase = ''
    "$out/bin/skwd-paper-v2" --version
  '';

  meta = {
    description = "Vulkan renderer for Wallpaper Engine scenes";
    homepage = "https://github.com/liixini/skwd-paper";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
