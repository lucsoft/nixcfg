# The two derivations a rebuild would realise, so nix can be asked what
# installing them would cost before any of it is fetched.
#
# Deliberately not part of versions.nix. That file promises to force no
# outPath and to cost about two seconds, and instantiating a whole system is
# neither: it writes the build graph out, which takes about fourteen seconds
# for the pair. Keeping them apart keeps that promise intact — and keeps the
# cheap answer cheap, which is the order the app asks its questions in.
#
{ nixpkgs, homeManager, repo, lockfile }:

let
  pkgs = import nixpkgs { config.allowUnfree = true; };
in

{
  # What `nixos-rebuild --file` builds, reached the same way it reaches it.
  system = (import "${nixpkgs}/nixos" {
    configuration = { imports = [ "${repo}/configuration.nix" ]; };
  }).system;

  # What `home-manager switch` builds. check = false because the assertions
  # are for a real switch; here the derivation is all that is wanted.
  home = (import "${homeManager}/modules" {
    inherit pkgs;
    configuration = "${repo}/home.nix";
    extraSpecialArgs.npinsSources = (import "${repo}/npins") {
      input = builtins.fromJSON (builtins.readFile lockfile);
    };
    check = false;
  }).activationPackage;
}
