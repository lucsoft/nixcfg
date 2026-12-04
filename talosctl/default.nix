# talosctl, pinned to the Talos release the machines run rather than the one
# nixpkgs carries (26.05 ships 1.13): Talos wants the client to match the
# node, and the Talos containers (`talosctl containers --namespace
# taloscontainers`, ContainerStatus) are new in 1.15. The repo ships no
# flake, so this takes upstream's release binary, a static Go build.
# Update: bump `version`, then take the hash from the release's
# sha256sum.txt (`nix hash convert --hash-algo sha256 --to sri <hex>`).
# Back to nixpkgs' talosctl once it has caught up.
{ lib, stdenvNoCC, fetchurl, installShellFiles }:

stdenvNoCC.mkDerivation rec {
  pname = "talosctl";
  version = "1.15.0-beta.1";

  src = fetchurl {
    url = "https://github.com/siderolabs/talos/releases/download/v${version}/talosctl-linux-amd64";
    hash = "sha256-JU+dADvfCnK1nyhc3rxNJGNldx6ZAZ3Q9wuAKNghuKM=";
  };

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;
  dontPatchELF = true;

  nativeBuildInputs = [ installShellFiles ];

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/talosctl
    installShellCompletion --cmd talosctl \
      --bash <($out/bin/talosctl completion bash) \
      --zsh <($out/bin/talosctl completion zsh) \
      --fish <($out/bin/talosctl completion fish)
    runHook postInstall
  '';

  meta = {
    description = "CLI for Talos Linux";
    homepage = "https://github.com/siderolabs/talos";
    license = lib.licenses.mpl20;
    mainProgram = "talosctl";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}
