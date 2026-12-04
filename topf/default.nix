# topf, the Talos orchestrator by PostFinance.
# Not in nixpkgs and the repo ships no flake, so this takes the goreleaser
# binary. Building from source would need Go 1.27, newer than the pinned
# nixpkgs carries. The binary is a static Go build and runs unpatched.
# Update: bump `version`, then
# `nix store prefetch-file <url>` for the new hash.
{ lib, stdenvNoCC, fetchurl }:

stdenvNoCC.mkDerivation rec {
  pname = "topf";
  version = "0.6.2";

  src = fetchurl {
    url = "https://github.com/postfinance/topf/releases/download/v${version}/topf_linux_amd64.tar.gz";
    hash = "sha256-eT3IfJemVF/XPbgsNVgwZkTZ5pFAEPJjbRRwz1UnJAU=";
  };

  sourceRoot = ".";
  dontConfigure = true;
  dontBuild = true;
  # The binary is UPX-packed: no section headers for strip or patchelf to
  # work on, and rewriting it would break the decompressor stub.
  dontStrip = true;
  dontPatchELF = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 topf $out/bin/topf
    runHook postInstall
  '';

  meta = {
    description = "Talos orchestrator by PostFinance";
    homepage = "https://github.com/postfinance/topf";
    license = lib.licenses.mit;
    mainProgram = "topf";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
