# nix-build ~/nixcfg/victory/rdna.nix -o ~/victory-rdna
# XaviFortes/VIctory-RDNA: a fork of avatarmanz/VIctory-7900XTX, itself
# merged with Belobug's AMD work, tuned for RDNA cards. Built the same way as
# ./package.nix, with the patches that fork still lacks.
{
  pkgs ? import <nixpkgs> { },
}:

pkgs.callPackage ./package.nix {
  # main; the fork cuts no releases.
  victorySource = pkgs.fetchFromGitHub {
    owner = "XaviFortes";
    repo = "VIctory-RDNA";
    rev = "9cd7782be172afe9611b1e520b77d4d0aed4c71a";
    hash = "sha256-Sx9AvW9Ln+WKQcU8D5CzG9GshXIsOvtChf8xDu4kKkk=";
  };
  victoryPatches = [
    # Belobug/VIctory-Belobug-AMD#421, less what the fork already has: only
    # the ambient pass's statistics stay out of Wine's HLSL compiler.
    ./rdna-linux-fixes.patch
    ./null-root-views.patch
    ./upstream-perf.patch
  ];
  # The fork's "fast" preset (scripts/rdna-preset.json) beyond what the
  # wrapper sets anyway. Left out: ports 1 and 2 (VICTORY_PORT_CONSTANTS,
  # VICTORY_PORT_DESCRIPTORS), a black picture under vkd3d-proton (#500),
  # and VICTORY_THIN_THREADS=14, slower than 8 on an 8-core CPU.
  extraDefaults = [
    "VICTORY_CARD_BUFFERS_MIN_MB=1"
    "VICTORY_PORT_BUFFERS=1"
    "VICTORY_INPLACE=2"
    "VICTORY_ASK_SPREAD=1"
    "VICTORY_RESIDENCY=1"
    "VICTORY_SYNC_FINE=1"
  ];
}
