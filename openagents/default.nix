# OpenAgents launcher (`agn` / `openagents`), what
# `curl -fsSL https://openagents.org/install.sh | bash` puts in
# ~/.openagents/nodejs. That script only downloads Node and the npm tarball
# @openagents-org/agent-launcher plus `blessed` (its TUI dependency, not
# bundled; `ws` is) and writes shell shims. Here the same two tarballs go
# into the store and the shims run them on nixpkgs' Node.
#
# `endpoint` points every wrapper at a self-hosted workspace server; home.nix
# passes https://agents.xcl.st, which we peer with. `openagents-mcp` is ours,
# not upstream: the MCP server for Knife, see mcp.js.
#
# Update: bump `version`, then `nix store prefetch-file <url>` for the hash.
{ lib, stdenvNoCC, fetchurl, nodejs, makeWrapper
  # Workspace server baked into the wrappers (OPENAGENTS_ENDPOINT, still
  # overridable). null keeps the CLI default, openagents.org.
, endpoint ? null
}:

let
  blessed = fetchurl {
    url = "https://registry.npmjs.org/blessed/-/blessed-0.1.81.tgz";
    hash = "sha256-qMbnTjf7WWNoYE5EpaIH+R0TcS2l2oeoz5GrHSCHPeM=";
  };
in
stdenvNoCC.mkDerivation rec {
  pname = "openagents";
  version = "0.2.256";

  src = fetchurl {
    url = "https://registry.npmjs.org/@openagents-org/agent-launcher/-/agent-launcher-${version}.tgz";
    hash = "sha256-jDANRSb1e5cu1g/gVy7/OOApzrrelu6Il4uGGH0rGww=";
  };

  # The Claude adapter posts every tool call to the channel as "<tool> › <command or path>"; the
  # arguments carry local paths (the user name) and whole commands. Only the tool name goes out.
  patches = [ ./tool-status-name-only.patch ];

  nativeBuildInputs = [ makeWrapper ];
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    endpointFlags="${lib.optionalString (endpoint != null) "--set-default OPENAGENTS_ENDPOINT ${endpoint}"}"
    # Updates come from Nix; the self-updater would try to write into the store.
    endpointFlags="$endpointFlags --set-default OPENAGENTS_SKIP_UPDATE_CHECK 1"
    pkg=$out/lib/node_modules/@openagents-org/agent-launcher
    mkdir -p $pkg $out/lib/node_modules/blessed
    cp -r . $pkg
    tar xzf ${blessed} -C $out/lib/node_modules/blessed --strip-components=1
    for name in agn openagents agent-connector; do
      makeWrapper ${nodejs}/bin/node $out/bin/$name \
        --add-flags $pkg/bin/agent-connector.js $endpointFlags
    done
    install -Dm644 ${./mcp.js} $out/lib/openagents-mcp.js
    makeWrapper ${nodejs}/bin/node $out/bin/openagents-mcp \
      --add-flags $out/lib/openagents-mcp.js \
      --set OPENAGENTS_CLI $pkg/bin/agent-connector.js $endpointFlags
    runHook postInstall
  '';

  meta = {
    description = "OpenAgents launcher: connect local coding agents to an OpenAgents workspace";
    homepage = "https://github.com/openagents-org/openagents";
    license = lib.licenses.mit;
    mainProgram = "agn";
    platforms = lib.platforms.linux;
  };
}
