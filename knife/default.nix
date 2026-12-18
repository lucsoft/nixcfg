{ lib, stdenv, src, autoPatchelfHook, makeWrapper, copyDesktopItems
, makeDesktopItem, libxkbcommon, libxcb, libx11, libdrm, libgbm, libglvnd
, vulkan-loader, wayland, libpulseaudio, alsa-lib, xdg-utils }:

# The preview URL stays the same across releases. Use the npins hash as
# the version identifier so every update also changes the package version.
stdenv.mkDerivation {
  pname = "the-knife";
  version = "preview-${builtins.substring 0 12 (builtins.convertHash {
    hash = src.hash;
    hashAlgo = "sha256";
    toHashFormat = "base16";
  })}";
  src = src.outPath;

  nativeBuildInputs = [ autoPatchelfHook makeWrapper copyDesktopItems ];

  # The binaries load graphics, input and audio libraries at runtime.
  runtimeDependencies = [
    libxkbcommon libxcb libx11 libdrm libgbm libglvnd vulkan-loader wayland
    libpulseaudio alsa-lib
  ];

  dontStrip = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 knife $out/libexec/knife
    install -Dm755 knife-helper $out/libexec/knife-helper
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
