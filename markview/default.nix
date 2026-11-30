# MarkView, a GTK Markdown editor with a live preview. No channel carries it;
# upstream ships only a Flatpak manifest, and this follows its install steps.
{
  lib,
  rustPlatform,
  src,
  pkg-config,
  wrapGAppsHook4,
  gtk4,
  libadwaita,
  gtksourceview5,
  webkitgtk_6_0,
}:

rustPlatform.buildRustPackage {
  pname = "markview";
  version = lib.removePrefix "v" src.version;
  inherit src;

  cargoLock.lockFile = "${src}/Cargo.lock";

  nativeBuildInputs = [
    pkg-config
    wrapGAppsHook4
  ];

  buildInputs = [
    gtk4
    libadwaita
    gtksourceview5
    webkitgtk_6_0
  ];

  # Its one test opens a GTK display, which the sandbox lacks.
  doCheck = false;

  # The app looks for its editor schemes in <prefix>/share/markview/styles.
  postInstall = ''
    mv $out/bin/gtk-markdown-viewer $out/bin/markview
    mkdir -p $out/share/markview
    cp -r data/styles $out/share/markview/
    install -Dm644 -t $out/share/icons/hicolor/256x256/apps \
      data/icons/hicolor/256x256/apps/com.v8v88v8v88.MarkView.png
    install -Dm644 -t $out/share/applications data/com.v8v88v8v88.MarkView.desktop
    install -Dm644 -t $out/share/metainfo data/com.v8v88v8v88.MarkView.metainfo.xml
  '';

  meta = {
    description = "GTK Markdown editor with a live preview";
    homepage = "https://github.com/V8V88V8V88/MarkView";
    license = lib.licenses.gpl2Only;
    mainProgram = "markview";
  };
}
