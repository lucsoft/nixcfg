# Packaging for wpebg. Used from home.nix as `callPackage ./wpebg { }`.

{ lib
, stdenvNoCC
, glib
, callPackage
, gjs
, gobject-introspection
, gtk4
, libadwaita
, libsoup_3
, glib-networking
, wrapGAppsHook4
, makeWrapper
, steamcmd
, passt
, writeShellScript
, vte-gtk4
, webkitgtk_6_0
, skwdPin
, gst_all_1
}:

let
  uuid = "wpebg@lucsoft.de";

  # The player and the effect, in C, reached from extension.js as
  # `gi://WpeBg`, and the viewer's scene preview as `gi://WpeBgGtk`.
  # Passthru so home.nix can put it on the Shell's GI_TYPELIB_PATH.
  girLib = callPackage ./lib { };
  sceneRenderer = callPackage ./skwd-paper.nix { inherit skwdPin; };
  steamcmdRooted = steamcmd.override { steamRoot = "$WPEBG_STEAMCMD_ROOT"; };
  # Steam drops a second session of the same account from the same local
  # address ("Session Replaced"), which logged the desktop client off. A
  # namespace with its own address makes SteamCMD a different machine.
  downloadClient = writeShellScript "wpebg-steamcmd" ''
    exec ${lib.getExe' passt "pasta"} --quiet --config-net -4 \
      -a 10.213.0.2 -n 24 -g 10.213.0.1 -- ${lib.getExe steamcmdRooted} "$@"
  '';
  previewPlugins = with gst_all_1; [
    gstreamer gst-plugins-base gst-plugins-good gst-plugins-bad gst-libav
  ];
in

stdenvNoCC.mkDerivation {
  pname = "gnome-shell-extension-wpebg";
  version = "0.1.0";

  src = ./.;

  # glib for glib-compile-schemas; the compiled schema has to sit next to
  # extension.js.
  nativeBuildInputs = [ glib gobject-introspection wrapGAppsHook4 makeWrapper ];
  buildInputs = [ gtk4 libadwaita libsoup_3 glib-networking vte-gtk4 webkitgtk_6_0 ];
  dontWrapGApps = true;

  installPhase = ''
    runHook preInstall

    dir=$out/share/gnome-shell/extensions/${uuid}

    install -Dm644 metadata.json extension.js prefs.js workshop.js workshop-store.js steam-progress.js \
      desktop-window.js web.js web-view.js -t $dir
    install -Dm644 de.lucsoft.wpebg.Workshop.desktop -t $out/share/applications
    install -Dm644 de.lucsoft.wpebg.Workshop.svg -t $out/share/icons/hicolor/scalable/apps

    install -Dm644 schemas/de.lucsoft.wpebg.gschema.xml \
      $dir/schemas/de.lucsoft.wpebg.gschema.xml
    glib-compile-schemas $dir/schemas

    runHook postInstall
  '';

  preFixup = ''
    makeWrapper ${lib.getExe gjs} "$out/bin/wpebg-workshop" \
      "''${gappsWrapperArgs[@]}" \
      --prefix GI_TYPELIB_PATH : "${girLib}/lib/girepository-1.0" \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${lib.makeSearchPathOutput "lib" "lib/gstreamer-1.0" previewPlugins}" \
      ${lib.optionalString stdenvNoCC.hostPlatform.isx86_64 "--set WPEBG_STEAMCMD ${downloadClient}"} \
      --add-flags "-m $out/share/gnome-shell/extensions/${uuid}/workshop-store.js"
    # The renderers for web and scene wallpapers; the extension finds them
    # next to its own directory. skwd-paper finds its Vulkan half next to
    # the link's target.
    makeWrapper ${lib.getExe gjs} "$out/bin/wpebg-web" \
      "''${gappsWrapperArgs[@]}" \
      --prefix GST_PLUGIN_SYSTEM_PATH_1_0 : "${lib.makeSearchPathOutput "lib" "lib/gstreamer-1.0" previewPlugins}" \
      --add-flags "-m $out/share/gnome-shell/extensions/${uuid}/web.js"
    ln -s ${sceneRenderer}/bin/skwd-paper-v2 "$out/bin/wpebg-scene"
    substituteInPlace "$out/share/applications/de.lucsoft.wpebg.Workshop.desktop" \
      --replace-fail "Exec=wpebg-workshop" "Exec=$out/bin/wpebg-workshop"
  '';

  passthru = {
    extensionUuid = uuid;
    inherit girLib;
  };

  meta = {
    description = "Shows a Wallpaper Engine wallpaper as the GNOME desktop background";
    platforms = lib.platforms.linux;
  };
}
