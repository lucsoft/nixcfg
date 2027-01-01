# Title bars for floating windows, in the look of libadwaita. nixpkgs keeps the
# plugin on the release for its Hyprland. Added here: no bar for programs that
# draw their own, none while a tiled window is dragged, and the details that
# libadwaita draws differently: icon, line, hover, backdrop, square content.

{ hyprlandPlugins }:

hyprlandPlugins.hyprbars.overrideAttrs (old: {
  patches = (old.patches or [ ]) ++ [ ./adwaita.patch ];
  postPatch = (old.postPatch or "") + ''
    cp ${./own-bar.cpp} own-bar.cpp
    cp ${./ownBar.hpp} ownBar.hpp
  '';
})
