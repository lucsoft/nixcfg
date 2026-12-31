{ callPackage, ardiaPin }:

# Ardia's own packaging, taken from its flake without using it as one:
# `packaging/nix/package.nix` builds the release tarball, and `stable.json`
# holds the version and hash, which upstream moves with each stable release. So
# `npins update ardia` is all it takes. The launcher picks Wayland in a
# Wayland session by itself.
callPackage "${ardiaPin}/packaging/nix/package.nix" {
  release = builtins.fromJSON (builtins.readFile "${ardiaPin}/packaging/nix/stable.json");
}
