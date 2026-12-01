# The Wine side of ./package.nix, apart from any program: Wine staging with
# a faster wineserver, vkd3d-proton for D3D12, DXVK's dxgi and Microsoft's
# d3dcompiler_47. `victory-wine <exe> [args...]` runs a Windows program in
# $WINEPREFIX with them.
{
  lib,
  pkgsCross,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  meson,
  ninja,
  glslang,
  wineWow64Packages,
  writeShellApplication,
  runCommand,
  coreutils,
  # For GPU hangs: vkd3d-proton with its trace code, which VKD3D_CONFIG=breadcrumbs needs.
  vkd3dTrace ? false,
  # vkd3d-proton's descriptor QA: a heap access of the wrong descriptor type
  # reads a null descriptor instead. The title's compute shader
  # 1a57b95253a5aabb reads a constant buffer from heap slots that hold
  # textures; RADV took the texture's bits for a buffer address near 0, the
  # wave faulted and the gfx ring hung until the kernel reset it. Off: with
  # view heaps of 2^22 (VKD3D_VIEW_HEAP_SIZE below) VIctory keeps a raw twin
  # of every slot and its shaders read constant buffers through it (renderer
  # port 5), a null raw view for a texture's slot, so that read finds zeros.
  # QA made a command buffer before every ExecuteCommandLists that the
  # submit waited for, and checks in shaders: frame 31.3 -> 29.6 ms, no hang
  # in a full run (2026-11-29). Turn it on again for a scene that hangs.
  descriptorQa ? false,
  # ./wine-virtual-writewatch.patch in the Wine that runs the program. With
  # fastQpc: frame 32.9 -> 32.2 ms, the card's wait for the CPU 4.6 -> 3.9 ms
  # (one run each, 2026-11-29). The runs of 2026-11-28/29 that had found no
  # change ran stock Wine (wineRun's loaders still led back to the stock tree).
  writeWatchOutsideLock ? true,
  # ./wine-tsc-qpc.patch: QueryPerformanceCounter from the TSC instead of a
  # syscall per call (1.2 % of the title's samples were in it). Measured
  # together with the one above.
  fastQpc ? true,
  # ./wine-sec-reserve-views.patch: the pages of a SEC_RESERVE section view stay
  # inaccessible until committed, as on Windows. Stock Wine maps every page of
  # a section view readable and writable, so the first touch of an uncommitted
  # page never faults: XCL_PAGE_ALIAS=1 commits pages lazily on that fault and
  # never saw them (its pages read zeros; notes in xcl-nix wine-sec-reserve.md).
  secReserveViews ? true,
  # ./wine-vulkan-placed-host-import.patch in win32u, and
  # WINE_VK_PLACED_HOST_IMPORT=1: a host pointer the program imports into
  # Vulkan becomes memory of the driver's mapped at that pointer, so the card
  # reads it with no userptr. A userptr fails for Wine's sections (libdrm asks
  # for anonymous memory only), and without that flag amdgpu walks its page
  # tables at every submission: renderer port 1's 185 MB made vkd3d_queue do
  # nothing else (hmm_vma_walk_pmd, 2026-11-29), the intro ran at half speed
  # and the title never got past its loading screen.
  placedHostImport ? true,
}:

let
  cross = pkgsCross.mingwW64;
  wine = wineWow64Packages.staging;

  # Only the Wine that runs the program carries these; vkd3d-proton's widl
  # and the wineserver come from the stock one. These patches are ntdll's
  # alone, so only ntdll is built from the patched source (its 64-bit PE
  # and Unix halves), not all of Wine.
  runPatches =
    lib.optional writeWatchOutsideLock ./wine-virtual-writewatch.patch
    ++ lib.optional fastQpc ./wine-tsc-qpc.patch
    ++ lib.optional secReserveViews ./wine-sec-reserve-views.patch;
  win32u = wine.overrideAttrs (old: {
    pname = "wine-win32u-victory";
    patches = (old.patches or [ ]) ++ [ ./wine-vulkan-placed-host-import.patch ];
    outputs = [ "out" ];
    buildFlags = [ "dlls/win32u/win32u.so" ];
    installPhase = ''
      install -Dm755 dlls/win32u/win32u.so $out/lib/wine/x86_64-unix/win32u.so
    '';
    postInstall = "";
    doInstallCheck = false;
    separateDebugInfo = false;
  });
  ntdll = wine.overrideAttrs (old: {
    pname = "wine-ntdll-victory";
    patches = (old.patches or [ ]) ++ runPatches;
    outputs = [ "out" ];
    buildFlags = [ "dlls/ntdll/x86_64-windows/ntdll.dll" "dlls/ntdll/ntdll.so" ];
    installPhase = ''
      install -Dm644 dlls/ntdll/x86_64-windows/ntdll.dll $out/lib/wine/x86_64-windows/ntdll.dll
      install -Dm755 dlls/ntdll/ntdll.so $out/lib/wine/x86_64-unix/ntdll.so
    '';
    postInstall = "";
    doInstallCheck = false;
    separateDebugInfo = false;
  });
  # The stock Wine with those files swapped. Wine finds its libraries
  # beside its own binary (/proc/self/exe), so bin/ holds real copies and the
  # rest links back to the stock tree.
  wineRun =
    if runPatches != [ ] || placedHostImport then
      runCommand "wine-staging-victory-${wine.version}" { } (
        ''
          cp -rs ${wine} $out
          chmod -R u+w $out
          for f in $out/bin/*; do
            [ -L "$f" ] && [ "$(readlink "$f")" = ${wine}/bin/$(basename "$f") ] && cp --remove-destination ${wine}/bin/$(basename "$f") "$f"
          done
          # ntdll starts the process again through the loader beside itself,
          # and each loader takes ntdll.so from beside its own real path: as
          # links back to the stock tree they would run all of stock Wine.
          for f in wine wine-preloader; do
            cp --remove-destination ${wine}/lib/wine/x86_64-unix/$f $out/lib/wine/x86_64-unix/$f
          done
        ''
        + lib.optionalString (runPatches != [ ]) ''
          cp --remove-destination ${ntdll}/lib/wine/x86_64-windows/ntdll.dll $out/lib/wine/x86_64-windows/ntdll.dll
          cp --remove-destination ${ntdll}/lib/wine/x86_64-unix/ntdll.so $out/lib/wine/x86_64-unix/ntdll.so
        ''
        + lib.optionalString placedHostImport (
          # ntdll finds the other Unix libraries beside its own real path:
          # a link back to the stock tree would load the stock win32u.
          lib.optionalString (runPatches == [ ]) ''
            cp --remove-destination ${wine}/lib/wine/x86_64-unix/ntdll.so $out/lib/wine/x86_64-unix/ntdll.so
          ''
          + ''
            cp --remove-destination ${win32u}/lib/wine/x86_64-unix/win32u.so $out/lib/wine/x86_64-unix/win32u.so
          ''
        )
      )
    else
      wine;

  # The program compiles its own HLSL at run time; Wine's builtin
  # d3dcompiler_47 lacks InterlockedOr on byte buffers, so VIctory's indirect
  # argument clamp fails and every indirect draw is dropped. The DLL
  # winetricks installs, from the same place.
  d3dcompiler = fetchurl {
    url = "https://raw.githubusercontent.com/mozilla/fxc2/9aba9b11079303d5577e0e3eb455f4d00f3b5946/dll/d3dcompiler_47.dll";
    hash = "sha256-RDK70aOQh08/ClA9RcxI00arw6jAITwon0thW/DuhPM=";
  };

  # For dxgi; vkd3d-proton presents through it.
  dxvk = stdenvNoCC.mkDerivation rec {
    pname = "dxvk-windows";
    version = "3.1.1";
    src = fetchurl {
      url = "https://github.com/doitsujin/dxvk/releases/download/v${version}/dxvk-${version}.tar.gz";
      hash = "sha256-QFZbSnJKrcRDP6TgELSyORbZsfG67uZOFxhtuU9U5gg=";
    };
    installPhase = "install -Dm644 -t $out/bin x64/*.dll";
  };

  # No vtable patch: VIctory calls host D3D12 directly and swaps none.
  # master, not v3.1: older dxil-spirv asserts on or recurses through some of
  # the title's pipelines, which then stay "being made" for good, and its
  # SPIR-V for the first mesh shader crashes RADV's spirv_to_nir. The commit
  # docs/proton.md of Belobug/VIctory-Belobug-AMD#248 names.
  vkd3d-proton = cross.stdenv.mkDerivation {
    pname = "vkd3d-proton-windows";
    version = "3.1-unstable-2026-11-25";
    src = fetchFromGitHub {
      owner = "HansKristian-Work";
      repo = "vkd3d-proton";
      rev = "71cae091b06571e51446cf2a937f0b04c237c04d";
      fetchSubmodules = true;
      hash = "sha256-4EHYkhyZwrAJ52btQB//UtRTl5oNnnCpD+sNpAMMz44=";
    };
    # The QA records' reads come from a copy in the PC's memory, not from the
    # heap's host-visible device memory, which the CPU reads uncached: the
    # descriptor copies spent 17 % of the process's time there.
    # Each descriptor written in one store rather than 16-byte pieces, so a
    # shader that indexes the heap never reads one half old, half new.
    # A host pointer it cannot import is an error, not memory of its own
    # that the caller takes for the pages at the address.
    # View heaps past D3D12's minimum of 10^6 descriptors where RADV lacks
    # VK_EXT_descriptor_heap (VKD3D_VIEW_HEAP_SIZE, set by the wrapper).
    patches = [
      ./vkd3d-atomic-descriptor-writes.patch
      ./vkd3d-host-import-no-fallback.patch
      ./vkd3d-view-heap-size.patch
    ]
      ++ lib.optional descriptorQa ./vkd3d-qa-cpu-mirror.patch;
    strictDeps = true;
    nativeBuildInputs = [ meson ninja glslang wine ]; # wine for widl
    buildInputs = [ cross.windows.pthreads ];
    mesonBuildType = "release";
    mesonFlags =
      [ "-Db_ndebug=true" ]
      ++ lib.optional vkd3dTrace "-Denable_trace=true"
      ++ lib.optional descriptorQa "-Denable_descriptor_qa=true";
    installPhase = ''
      install -Dm644 -t $out/bin libs/d3d12/d3d12.dll libs/d3d12core/d3d12core.dll
    '';
  };

  # The stock wineserver keeps a process's mapped views in a list and walks
  # it at every map and unmap; the title maps tens of thousands, which made
  # frames six times as long in #248 (Wine bug 60868). Only the server is
  # rebuilt, from this Wine's own source: client and server must speak the
  # same protocol.
  wineserver = wine.overrideAttrs (old: {
    pname = "wineserver-views-tree";
    patches = (old.patches or [ ]) ++ [ ./wineserver-views-tree.patch ];
    outputs = [ "out" ];
    buildFlags = [ "server/wineserver" ];
    # It loads its NLS files from ../share/wine beside itself.
    installPhase = ''
      install -Dm755 server/wineserver $out/bin/wineserver
      ln -s ${wine}/share $out/share
    '';
    postInstall = "";
    doInstallCheck = false;
    separateDebugInfo = false;
  });
in

writeShellApplication {
  name = "victory-wine";
  runtimeInputs = [ wineRun coreutils ];
  passthru = { inherit wine wineRun wineserver vkd3d-proton dxvk d3dcompiler; };
  text = ''
    export WINEDEBUG="''${WINEDEBUG:--all}"
    export WINEPREFIX="''${WINEPREFIX:-''${XDG_DATA_HOME:-$HOME/.local/share}/victory/prefix}"
    # Wine starts the server beside its own binary and reads no WINESERVER,
    # so the patched one is started first; Wine then connects to it. It
    # stays 10 s after the last process, and a server already running on
    # the prefix (wineserver -k ends it) is used instead.
    ${wineserver}/bin/wineserver -p10

    if [ ! -f "$WINEPREFIX/system.reg" ]; then
      mkdir -p "$WINEPREFIX"
      wineboot --init
      wineserver --wait
    fi
    # Relinked each start, as Wine updates restore theirs.
    for dll in ${vkd3d-proton}/bin/d3d12{,core}.dll ${dxvk}/bin/dxgi.dll; do
      ln -sf "$dll" "$WINEPREFIX/drive_c/windows/system32/$(basename "$dll")"
    done
    ln -sf ${d3dcompiler} "$WINEPREFIX/drive_c/windows/system32/d3dcompiler_47.dll"
    export WINEDLLOVERRIDES="d3d12,d3d12core,dxgi,d3dcompiler_47=n''${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
  ''
  + lib.optionalString descriptorQa ''
    # VICTORY_DESCRIPTOR_QA=0 runs without the checks, for measuring them.
    if [ "''${VICTORY_DESCRIPTOR_QA:-1}" != 0 ]; then
      export VKD3D_CONFIG="descriptor_qa_checks''${VKD3D_CONFIG:+,$VKD3D_CONFIG}"
      # Only the shaders in ./qa-shaders.txt keep the checks: in every shader
      # they cost the card 38.5 -> 27 ms of a frame (cache room the title's
      # data lost), and only those faulted. VICTORY_QA_ALL=1 checks them all.
      if [ "''${VICTORY_QA_ALL:-0}" != 1 ] && [ -z "''${VKD3D_QA_HASHES:-}" ]; then
        qa=${./qa-shaders.txt}
        export VKD3D_QA_HASHES="Z:''${qa//\//\\}"
      fi
    fi
  ''
  + lib.optionalString placedHostImport ''
    export WINE_VK_PLACED_HOST_IMPORT="''${WINE_VK_PLACED_HOST_IMPORT:-1}"
  ''
  + ''
    # 2^22 views: VIctory keeps a raw twin of every view heap slot past 2^21
    # (shaders read picked buffers and port 5's constants there) and turns
    # them off below that; the title's own heap has 1,245,184 slots.
    export VKD3D_VIEW_HEAP_SIZE="''${VKD3D_VIEW_HEAP_SIZE:-4194304}"
    export MESA_SHADER_CACHE_MAX_SIZE="''${MESA_SHADER_CACHE_MAX_SIZE:-8G}"

    # Existing Linux paths among the arguments become Z:\..., so
    # `victory run ~/games/foo` works. The program itself stays as it is.
    exe="$1"
    shift
    args=()
    for arg in "$@"; do
      if [[ "$arg" == /* && -e "$arg" ]]; then
        arg="Z:''${arg//\//\\}"
      fi
      args+=("$arg")
    done

    exec wine "$exe" "''${args[@]}"
  '';
}
