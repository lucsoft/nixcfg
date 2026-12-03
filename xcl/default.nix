# XCL, the Xbox Series X|S -> Windows compatibility layer, run under Wine.
# Upstream is Windows-only, so xcl.exe is cross-built with mingw; the Linux
# setup follows ivall/xcl#175.
{
  lib,
  callPackage,
  pkgsCross,
  applyPatches,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  unzip,
  zstd,
  meson,
  ninja,
  glslang,
  wineWow64Packages,
  writeShellApplication,
  coreutils,
  src,
  # A Mesa whose RADV the wrapper loads instead of the system's (null: the system's).
  vulkanDriver ? null,
  # For GPU hangs: vkd3d-proton with its trace code, which VKD3D_CONFIG=breadcrumbs needs.
  vkd3dTrace ? false,
  # vkd3d-proton's descriptor QA: a heap access of the wrong type, or to a destroyed
  # resource, reads a null descriptor instead of hanging the GPU (VIctory's runner too).
  # XCL_NIX_QA=0 at run time leaves the checks off.
  descriptorQa ? false,
  # The diff on top of the pinned source. Default: the local stack below. ~/xcl-nix's
  # build.sh passes one per build (its patches/mN.patch).
  stackPatch ? ./xcl-local-stack.patch,
  # The Wine to run under: ../xbox-wine (default; its win32u turns vkd3d's host-pointer imports
  # into driver memory mapped at the pointer, WINE_VK_PLACED_HOST_IMPORT, so amdgpu gets no
  # userptr to walk at every submission; its ntdll and wineserver patches come along), built from
  # the same wineWow64Packages as this package. null: stock staging.
  wineRunner ? callPackage ../xbox-wine { inherit wineWow64Packages; },
}:

let
  cross = pkgsCross.mingwW64;
  # Staging carries the userfaultfd write watches; without them vkd3d-proton
  # silently gives the GPU its own copy of title memory.
  wine = wineWow64Packages.staging;
  runWine = if wineRunner == null then wine else wineRunner.passthru.wineRun;

  # Patched before the build rather than in it, so Cargo reads the patched Cargo.lock: #688
  # makes windows-core a direct dependency.
  xclSrc = applyPatches {
    name = "xcl-source";
    inherit src;
    patches = [
      # The default stackPatch: one diff of the local stack on top of the pin, rebuilt from a branch of open PRs:
      # #1398 (GVN-off retry for refused compute PSOs), #871's memory commit (no write watch on
      # the coherent window under Wine), #684, #688, #1044, #1385, #1580, #2009
      # (XCL_COHERENT_HEAPS=sparse:N, with #1993's copy-back lanes), #1428 (dispatches past 65 535
      # groups), #751 (title texture reads past the coherent window through a safe copy), #2205
      # (XCL_GPU_CULPRIT_ARGS), #1847 (sparse readbacks keep pending CPU writes), #2224 (a failed
      # texture batch stops), #681 (XCL_SHORT_MOVIES), #1835 (small textures packed), #1244,
      # #1215 (heap indices bounded), #455 (texture uploads on the title's queue), #1819
      # (per-queue CPU writes, atomic 64-bit), #2270 (a texture unmapped only after the work
      # before it), #794, a bound on sparse waits (XCL_SPARSE_WAIT_MS), XCL_GPU_WAIT_TIMEOUT_MS
      # actually used by the GPU wait watchdog, and local hang diagnostics. See ivall/xcl#505 for
      # why each one is here.
      stackPatch
    ];
  };

  xcl = cross.rustPlatform.buildRustPackage {
    pname = "xcl";
    version = "0-unstable-${builtins.substring 0 7 src.revision}";
    src = xclSrc;
    cargoLock.lockFile = "${xclSrc}/Cargo.lock";
    cargoBuildFlags = [ "--package" "xcl" ];
    # mimalloc's C thread-locals are emulated TLS with this GCC, whose emutls (libgcc_eh) calls
    # into mcfgthread; Rust links with -nodefaultlibs, so the static library is named here.
    RUSTFLAGS = "-L native=${cross.windows.mcfgthreads}/lib -C link-arg=-l:libmcfgthread.a -C link-arg=-lntdll -C link-arg=-lkernel32";
    # Windows executables; they cannot run on the build host.
    doCheck = false;
  };

  # Upstream's Windows build; nixpkgs only has the Linux one.
  dxc = stdenvNoCC.mkDerivation {
    pname = "dxc-windows";
    version = "1.9.2609";
    src = fetchurl {
      url = "https://github.com/microsoft/DirectXShaderCompiler/releases/download/v1.9.2609/dxc_2026_09_29.zip";
      hash = "sha256-rTGx/IRDF10gT3emEf2z7y7EJ1m9wvEWc2jeJKSn5/E=";
    };
    nativeBuildInputs = [ unzip ];
    sourceRoot = ".";
    # The zip uses backslashes as path separators; unzip fixes them but exits 1.
    unpackCmd = "unzip -q $curSrc || [ $? -eq 1 ]";
    installPhase = "install -Dm644 -t $out/bin bin/x64/dxcompiler.dll bin/x64/dxil.dll";
  };

  # nixpkgs has 2.7, the issue was measured against 3.1.
  dxvk = stdenvNoCC.mkDerivation rec {
    pname = "dxvk-windows";
    version = "3.1.1";
    src = fetchurl {
      url = "https://github.com/doitsujin/dxvk/releases/download/v${version}/dxvk-${version}.tar.gz";
      hash = "sha256-QFZbSnJKrcRDP6TgELSyORbZsfG67uZOFxhtuU9U5gg=";
    };
    installPhase = "install -Dm644 -t $out/bin x64/*.dll";
  };

  # XCL swaps the vtables of the D3D12 objects it wraps, and stock vkd3d-proton
  # identifies its objects by vtable, so it asserts or returns NULL. This is
  # the relaxed build from the issue; it goes once XCL wraps them in proxies.
  vkd3d-proton = cross.stdenv.mkDerivation (finalAttrs: {
    pname = "vkd3d-proton-windows";
    version = "3.1";
    src = fetchFromGitHub {
      owner = "HansKristian-Work";
      repo = "vkd3d-proton";
      tag = "v${finalAttrs.version}";
      fetchSubmodules = true;
      hash = "sha256-61stB+b8HS9X3ElpmUPW64ud7FtO8JXA4HliMcJKFj0=";
    };
    # ivall/xcl#775: v3.1's dxil-spirv loops forever or overflows the stack on some of a
    # retail game's compute programs while its world loads, until the game's watchdog
    # ends it; 53aac418 crashes in one of its compute PSO builds, older ones segfault on main's
    # direct DXIL (xcl-dev/xcl#1860). Upstream master of 2026-12-02: the structurizer rewrite,
    # bounded recursion (fcafdb1), insertvalue (4096eb8, Xbox DXC's 64-bit values) and the
    # extractvalue fix (42537c6) that XCL's cmpxchg results need.
    postUnpack = ''
      rm -rf source/subprojects/dxil-spirv
      cp -r ${
        fetchFromGitHub {
          owner = "HansKristian-Work";
          repo = "dxil-spirv";
          rev = "7ce4a2d2aae92fd4a078c10a59178bafa0668af0";
          fetchSubmodules = true;
          hash = "sha256-jaAEo1NIyMRoJfMm3y9Oxx0ccW+hNy4z3VrME8Rji6k=";
        }
      } source/subprojects/dxil-spirv
      chmod -R u+w source/subprojects/dxil-spirv
    '';
    patches = [
      ./vkd3d-proton-accept-foreign-vtables.patch
      # RADV keeps a command buffer's IB and upload buffer (up to 16 MiB) until its
      # VkCommandPool goes: with VKD3D_TRIM_RECYCLED / VKD3D_TRIM_RECREATE_POOL (set below)
      # an allocator's pool is re-created once it holds more than that many recycled command
      # buffers. In a GTA VI world the driver-side memory stays at ~2.6 GB instead of
      # growing to 4 GB in 600 s.
      ./trim.patch
      # dxil-spirv ends the process (std::terminate) on a groupshared pointer parameter,
      # which XCL's translated compute shaders have since xcl-dev/xcl#3655 (until #3707
      # inlines them): the game exits 3 while it builds its pipelines.
      ./dxil-spirv-groupshared-params.patch
    ]
      # With the runner, an import that fails is an error rather than memory of
      # vkd3d's own that XCL would take for the pages at the address.
      ++ lib.optional (wineRunner != null) ../xbox-wine/vkd3d-host-import-no-fallback.patch;
    strictDeps = true;
    nativeBuildInputs = [ meson ninja glslang wine ]; # wine for widl
    buildInputs = [ cross.windows.pthreads ];
    mesonBuildType = "release";
    mesonFlags = [ "-Db_ndebug=true" ] ++ lib.optional vkd3dTrace "-Denable_trace=true"
      ++ lib.optional descriptorQa "-Denable_descriptor_qa=true";
    installPhase = ''
      install -Dm644 -t $out/bin libs/d3d12/d3d12.dll libs/d3d12core/d3d12core.dll
    '';
  });
in

writeShellApplication {
  name = "xcl";
  runtimeInputs = [ runWine coreutils ];
  passthru = { inherit xcl dxc dxvk vkd3d-proton; wine = runWine;
    wineserver = if wineRunner == null then runWine else wineRunner.passthru.wineserver; };
  text = ''
    export WINEPREFIX="''${XCL_WINEPREFIX:-''${XDG_DATA_HOME:-$HOME/.local/share}/xcl/prefix}"
    export WINEDEBUG="''${WINEDEBUG:--all}"
  ''
  + lib.optionalString (wineRunner != null) ''
    # Wine starts the server beside its own binary, so the patched one first.
    ${wineRunner.passthru.wineserver}/bin/wineserver -p10
    export WINE_VK_PLACED_HOST_IMPORT="''${WINE_VK_PLACED_HOST_IMPORT:-1}"
  ''
  + ''

    if [ ! -f "$WINEPREFIX/system.reg" ]; then
      mkdir -p "$WINEPREFIX"
      wineboot --init
      wineserver --wait
    fi
    # In system32, not beside xcl.exe: XCL would take a d3d12core.dll there
    # for the Agility SDK. Relinked each start, as Wine updates restore theirs.
    for dll in ${vkd3d-proton}/bin/d3d12{,core}.dll ${dxvk}/bin/{dxgi,d3d11,d3d10core}.dll; do
      ln -sf "$dll" "$WINEPREFIX/drive_c/windows/system32/$(basename "$dll")"
    done

  ''
  + lib.optionalString (vulkanDriver != null) ''
    export VK_ICD_FILENAMES="''${VK_ICD_FILENAMES:-${vulkanDriver}/share/vulkan/icd.d/radeon_icd.x86_64.json}"
  ''
  + ''

    # One place for vkd3d-proton's pipeline cache, so `xcl shaders … --precompile --pipelines`
    # fills the cache the title then reads (by default it is the current folder), and room in
    # Mesa's for a retail game's compute pipelines (1 GB by default, which it outgrows).
    vkd3d_cache="''${XDG_CACHE_HOME:-$HOME/.cache}/xcl/vkd3d"
    mkdir -p "$vkd3d_cache"
    export VKD3D_SHADER_CACHE_PATH="''${VKD3D_SHADER_CACHE_PATH:-Z:''${vkd3d_cache//\//\\}}"
    export MESA_SHADER_CACHE_MAX_SIZE="''${MESA_SHADER_CACHE_MAX_SIZE:-8G}"

    # Give RADV back the buffers held by pools with more than four recycled handles.
    export VKD3D_TRIM_RECYCLED="''${VKD3D_TRIM_RECYCLED:-4}"
    export VKD3D_TRIM_RECREATE_POOL="''${VKD3D_TRIM_RECREATE_POOL:-1}"

    # A retail game's crash reporter sends minidumps out.
    export XCL_NETWORK="''${XCL_NETWORK:-0}"

    # vkd3d-proton tells shared fences apart by vtable too.
    export VKD3D_CONFIG="ignore_shared_fence''${VKD3D_CONFIG:+,$VKD3D_CONFIG}"
  ''
  + lib.optionalString descriptorQa ''
    if [ "''${XCL_NIX_QA:-1}" != 0 ]; then
      export VKD3D_CONFIG="descriptor_qa_checks,$VKD3D_CONFIG"
    fi
  ''
  + ''
    export WINEDLLOVERRIDES="d3d12,d3d12core,dxgi,d3d11,d3d10core=n''${WINEDLLOVERRIDES:+;$WINEDLLOVERRIDES}"
    export XCL_DXC_DIR="''${XCL_DXC_DIR:-Z:${lib.replaceStrings [ "/" ] [ "\\" ] "${dxc}/bin"}}"

    # Existing Linux paths become Z:\..., so `xcl run ~/games/foo` works.
    args=()
    for arg in "$@"; do
      if [[ "$arg" == /* && -e "$arg" ]]; then
        arg="Z:''${arg//\//\\}"
      fi
      args+=("$arg")
    done

    exec wine ${xcl}/bin/xcl.exe "''${args[@]}"
  '';
}
