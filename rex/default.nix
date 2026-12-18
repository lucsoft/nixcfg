# Rex, the terminal multiplexer. No channel carries it, and upstream only
# ships a prebuilt binary, wrapped in a flake.
#
# That flake is the whole packaging: its `outputs` builds the release binary
# and exports the two modules. There is no second file to `callPackage`, the
# way helium and claude-desktop have one, so this calls `outputs` itself with
# the arguments a flake would have passed it. Nothing here evaluates a lock
# file, so the package builds against the nixpkgs pinned in npins — `src` is
# the pinned tarball, which carries its own sources.json naming the Rex
# release and its checksum.
#
# `self` is the outputs themselves: both modules read
# `self.packages.<system>.rex` to default their `package` option, and the
# flake's checks reach back the same way. Nix ties the knot lazily.
#
# The nixpkgs argument has to look like the flake input of that name, which
# is both a path to import and an attrset with `lib`.
{ nixpkgs, src }:

let
  outputs = (import "${src}/flake.nix").outputs {
    self = outputs;
    nixpkgs = {
      outPath = nixpkgs;
      lib = import "${nixpkgs}/lib";
    };
  };
in
outputs
