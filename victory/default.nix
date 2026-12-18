# nix-build ~/nixcfg/victory -o ~/victory
{
  pkgs ? import <nixpkgs> { },
}:

pkgs.callPackage ./package.nix { }
