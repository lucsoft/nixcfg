{ lib, ardiaPin, appimageTools, buildFHSEnv, fetchurl, makeWrapper, stdenv, cacert }:

# Nothing in nixpkgs carries Ardia; the AppImage is the one Linux format
# that brings its own libraries. Its launcher runs Chromium's sandbox
# through user namespaces, which NixOS allows, so it needs no setuid helper.
# The version is the stable release the `ardia` pin tracks, so
# `npins update ardia` moves it; the AppImage hash below follows by hand
# (the build fails with the right one).
let
  pname = "ardia";
  version = lib.removePrefix "v" ardiaPin.version;

  src = fetchurl {
    url = "https://github.com/ardia-browser/ardia/releases/download/v${version}/Ardia-${version}-linux-x64.AppImage";
    hash = "sha256-X1tofp2+6f7aEAb7ce2RdPaDrrqdZNW7+P+rOrIUyds=";
  };

  contents = appimageTools.extract { inherit pname version src; };

  # The control CLI ships inside the AppImage; the app would otherwise
  # install its own copy into ~/.local. Since 0.2.51 it is native: `ardia`
  # launches `ardia-core`, a Bun executable whose script rides inside the
  # binary, and patchelf breaks that ("Bun is a fast JavaScript runtime"
  # instead of the CLI). So the files stay as shipped and run in an FHS
  # environment, where the stock loader exists. CA certificates are looked
  # up where NixOS keeps none, hence SSL_CERT_FILE.
  cliTarball = "${contents}/lib/ardia/cli/ardia-cli-${version}-linux-x64.tar.gz";

  cliFiles = stdenv.mkDerivation {
    pname = "ardia-cli-files";
    inherit version;
    src = cliTarball;
    dontFixup = true;
    installPhase = "cp -r . $out";
  };

  cli = buildFHSEnv {
    name = "ardia";
    targetPkgs = _: [ stdenv.cc.cc.lib ];
    runScript = "${cliFiles}/bin/ardia";
    extraBwrapArgs = [
      "--setenv" "SSL_CERT_FILE" "${cacert}/etc/ssl/certs/ca-bundle.crt"
    ];
  };
in
appimageTools.wrapType2 {
  inherit pname version src;

  # XWayland until ardia-browser/ardia#3340 is fixed: on native Wayland a
  # tab dragged in the sidebar moves the whole window instead.
  #
  # The browser and the CLI both want to be `ardia`. A bare word first
  # (`ardia config …`) or a CLI flag goes to the CLI; URLs, browser flags
  # and no arguments go to the browser.
  extraInstallCommands = ''
    source ${makeWrapper}/nix-support/setup-hook
    mv $out/bin/ardia $out/bin/ardia-browser
    wrapProgram $out/bin/ardia-browser --add-flags --ozone-platform=x11

    cat > $out/bin/ardia <<'EOF'
    #!${stdenv.shell}
    case "''${1-}" in
      -h|--help|--version|--skill|--port*|--ws*|--data-dir*|--timeout*|--json)
        exec ${cli}/bin/ardia "$@" ;;
      *[.:/]*) ;;
      [a-z]*) exec ${cli}/bin/ardia "$@" ;;
    esac
    exec @out@/bin/ardia-browser "$@"
    EOF
    substituteInPlace $out/bin/ardia --replace-fail @out@ $out
    chmod +x $out/bin/ardia

    install -Dm444 ${contents}/ardia.desktop $out/share/applications/ardia.desktop
    substituteInPlace $out/share/applications/ardia.desktop \
      --replace-fail 'Exec=AppRun' 'Exec=ardia-browser'
    install -Dm444 ${contents}/ardia.png \
      $out/share/icons/hicolor/256x256/apps/ardia.png
  '';
}
