{ lib, stdenv, fetchurl, autoPatchelfHook, makeWrapper, copyDesktopItems
, makeDesktopItem, libxkbcommon, libxcb, libx11, libdrm, libgbm, libglvnd
, vulkan-loader, wayland, libpulseaudio, alsa-lib, xdg-utils }:

# The Knife ships as a single prebuilt binary that only links libc and
# libm; graphics, input and audio libraries are all dlopened, hence
# runtimeDependencies. The URL always serves the newest preview, so the
# hash breaks on every release; the version is whatever channels.json in
# the same folder says.
stdenv.mkDerivation rec {
  pname = "the-knife";
  version = "0.2.22";

  src = fetchurl {
    url = "https://file.paperclover.net/shr/the-knife/the-knife-x86_64-linux.tar.xz";
    hash = "sha256-wtkdIEcJvWLDSESSm7NMs7NCI0LHHv7aP875HKhRPxM=";
  };

  nativeBuildInputs = [ autoPatchelfHook makeWrapper copyDesktopItems ];

  runtimeDependencies = [
    libxkbcommon libxcb libx11 libdrm libgbm libglvnd vulkan-loader wayland
    libpulseaudio alsa-lib
  ];

  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 knife $out/libexec/knife
    install -Dm644 knife.png \
      $out/share/icons/hicolor/1024x1024/apps/net.paperclover.knife.png
    makeWrapper $out/libexec/knife $out/bin/knife \
      --prefix PATH : ${lib.makeBinPath [ xdg-utils ]}
    runHook postInstall
  '';

  desktopItems = [
    (makeDesktopItem {
      name = "net.paperclover.knife";
      desktopName = "The Knife";
      exec = "knife";
      icon = "net.paperclover.knife";
      startupWMClass = "net.paperclover.knife";
      categories = [ "Development" ];
    })
  ];

  meta = {
    description = "The Knife, a desktop app for coding agents";
    homepage = "https://paperclover.net";
    license = lib.licenses.unfree;
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
    platforms = [ "x86_64-linux" ];
    mainProgram = "knife";
  };
}
