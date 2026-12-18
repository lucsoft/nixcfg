# VIctory, Belobug's AMD fork: runs an Xbox Series title natively from the
# user's own dump. Upstream builds with MSVC for Windows only, so victory.exe
# is cross-built with mingw and run under Wine (../xbox-wine), the same
# way as ../xcl.
{
  lib,
  callPackage,
  pkgsCross,
  applyPatches,
  stdenvNoCC,
  fetchurl,
  fetchFromGitHub,
  unzip,
  writeShellApplication,
  symlinkJoin,
  coreutils,
  gawk,
  gnused,
  gnugrep,
  procps,
  systemd,
  # Belobug's a-publier branch: the AMD work goes there, main is stale.
  victorySource ? fetchFromGitHub {
    owner = "Belobug";
    repo = "VIctory-Belobug-AMD";
    rev = "4eb6cfdf9e61cb112f1f811344ec0dd309eddd6c";
    hash = "sha256-sypm6ML6YUOXKTSsJR9qnOxSFekm08kYV5MkJFo7hzg=";
  },
  # The `diagnostics` feature, which upstream's own launcher builds with.
  diagnostics ? true,
  # What runs it; see ../xbox-wine for its own options.
  wineRunner ? callPackage ../xbox-wine { },
  # What goes on top of `victorySource`; the defaults are for Belobug's a-publier.
  victoryPatches ? null,
  # Patches tried on top of the defaults, for building a variant without
  # changing the list (nix-build -E '… callPackage ./package.nix
  # { extraPatches = [ /path/to.patch ]; }').
  extraPatches ? [ ],
  # Settings the wrapper adds to upstream's, as NAME=value.
  extraDefaults ? [ ],
  # A log line per frame of what draw.rs State::tables does and how often
  # another list made the same table: whether a cache of tables across
  # lists would pay (~/victory-nix/model/tables.qnt). Needs `diagnostics`.
  freshTableStats ? false,
}:

let
  cross = pkgsCross.mingwW64;

  victorySrc = applyPatches {
    name = "victory-source";
    src = victorySource;
    patches = if victoryPatches != null then victoryPatches else [
      # Belobug/VIctory-Belobug-AMD#421 on a-publier: a pipeline library
      # vkd3d-proton accepts (none was ever kept under Wine), 64 MB stacks for
      # the pipeline workers (deep compiles overflow them under Wine), and
      # built-in shaders Wine's HLSL compiler and root signatures accept.
      ./linux-proton-fixes.patch
      # Root CBVs and SRVs that find no copy point at a zeroed buffer rather
      # than at 0, which faults on RADV and hangs the gfx ring.
      ./null-root-views.patch
      # Open pull requests on a-publier, for the submitting thread: #443 (list
      # threads no longer queue behind copies being made), #478 (the write
      # guard leaves memory alone that is not a view: a SIGSEGV under Wine),
      # #247's watch.rs (Wine answers no MemoryRegionInformationEx, so every
      # hole was asked about), #503 (graphics blocks get write-watched memory
      # instead of being refreshed whole) and #548 (the indexed-texture pass
      # sorts only its batch).
      ./upstream-perf.patch
      # Our own, benchmarked with victory-bench:
      # - renderer port RT part 1 from XaviFortes/VIctory-RDNA (84917c3), off
      #   unless VICTORY_PORT_RT=1: no faster than the next point alone;
      # - on by default: a constant buffer filled behind a copy at its place
      #   in its own list, whose source shaders write, is read from that
      #   source on the card instead of waiting for every flight
      #   (VICTORY_PORT_RT_CARD=0 turns it off): frame 72 -> 67 ms;
      # - the landing ring of zocram4cc/victory-linux-perf ee843f5 (from
      #   olivertgwalton/victory-rx6600 fd407bf), with the root signature
      #   made from the ring's own compare shader (#421 made it from the
      #   plain one, which vkd3d-proton refused for the ring's pipeline);
      #   VICTORY_LAND_RING_MB sizes it (128; 384 was no faster);
      # - VICTORY_WC_NO_BACK, VICTORY_WC_STATS and VICTORY_WC_CENSUS from
      #   singlag/VIctory-Belobug-AMD (cab8a6d58..0834177e0, Belobug #477);
      # - renderer port 8, VICTORY_PORT_WAITS (olivertgwalton/victory-rx6600
      #   ee19626ad), A/B-able, with a wake on our own stores of GPU values;
      # - VICTORY_BURY_ASIDE (zocram4cc 0f4de9e), off: no difference here;
      # - the Zen 4 copy loop and AVX-512 masked stores of
      #   triippywhale/VIctory-7900XTX#43 (safecopy, shadow, cores);
      # - the relay's fetch joins pieces that lie next to each other into
      #   one copy (VICTORY_FETCH_JOIN=0: one each): ~1,200 copies a frame
      #   become ~130, the same bytes to the same places;
      # - diagnostics: protection changes split into making read-only and
      #   giving write access back, the relay's fetch time split, and
      #   switches for A/B runs that made no difference here (off by
      #   default): VICTORY_GUARD_REST_LONG, VICTORY_LAND_HELPER (the idea of
      #   TaynanGT/Vice-Tay#284), VICTORY_WS_QUERY=0, VICTORY_FETCH_POLL,
      #   VICTORY_LAND_THREADS_B, and the causal tests VICTORY_SLOW_LISTS
      #   and VICTORY_SLOW_LAND (landings 25 % slower: frame +5-6 ms, so the
      #   title's frame waits for them).
      ./tune.patch
      # A null CBV from the title replaces the slot's old view instead of
      # leaving it (triippywhale/VIctory-7900XTX 0de9b5bb, draw.rs by hand):
      # one source of the QA's UNIFORM_BUFFER-found-SAMPLED_IMAGE mismatch,
      # which without the QA reads a texture's bits as an address.
      ./null-cbv-replaces-slot.patch
      # A list holds one reference to each resource its dynamic descriptor
      # slots view while it records, instead of every slot taking and mostly
      # dropping one per draw: eight recording threads bounced the same
      # reference counts. Once it has run, its slots hold them as before:
      # given back, a slot still names its resource and shaders that index
      # the heap read it (the list letting go then faulted the card). Until
      # then a slot keeps its old one, so its lock is taken at landing and
      # not per draw. VICTORY_LIST_HOLDS=0: as before. Checked in
      # ~/victory-nix/model/lifetime.qnt (keepLate).
      ./list-holds-resources.patch
      # Renderer port 1 opens its heap on the title's own addresses when
      # Wine makes a host pointer import memory of the driver's there
      # (WINE_VK_PLACED_HOST_IMPORT, ../xbox-wine): a view of ours
      # would keep the old pages.
      ./port1-placed-host-import.patch
      # mimalloc under the global allocator: the recording threads allocate
      # thousands of small blocks a frame, and Wine's heap serialises every
      # size it has not moved to its lock-free bins. Frame 34.7 -> 33.2 ms
      # (means of three and two runs, port 1 on, 2026-11-29).
      ./mimalloc.patch
      # Correctness fixes from live forks (2026-11-29 survey of the remotes in
      # ~/victory-src): the placed-view shape leak (randomguy12000/VIctorious
      # 966194b019: 3.7 million shapes in 35 minutes), raw twins off 16 bytes
      # so trees and palms stop dropping out (singlag c135ec0008, d88b85f2de,
      # 02c889ff40; VICTORY_TWIN_EXACT), three small leaks (triippywhale
      # b524a4551a), split submissions giving their tables' slots back
      # (triippywhale 1bb619c8a7), shader fixes s_min/s_max SCC and v_cube
      # denormals (singlag 13388d9858, 144e1ed5e6) and v_div_fixup_f32 (zocram4cc
      # c3ab378d80), fences keeping COM references in queue waits (zocram4cc
      # c7493336).
      ./fork-correctness-fixes.patch
      # Glitches (2026-11-29): the voxel visibility shader with a wave64 mask
      # kept in scalars (Leo baf61a83), BC7 rotation bits only in modes 4 and 5 (edsuuu
      # d409f8cd; VICTORY_BC7_ROTATION=0: as before), formats 189-191 behind
      # VICTORY_FORMATS_189_191=1 (edsuuu 6154172d).
      ./glitch-fixes.patch
      # Mono convolutions in the audio DSP, so phone calls, TVs and reverb
      # are heard (Yve e6398f25, from edsuuu/VI-BR-PORT).
      ./audio-dsp-convolve.patch
      # An upload of a texture's title memory recorded before the host GPU
      # wrote the texture by a copy is left out at submission: written-down
      # lists run in another order than the title submits them, and such an
      # upload put the old bytes over a character's baked skin (most faces
      # and bodies were bare, 2026-11-29; edsuuu's VICTORY_BAKE_KEEP painted
      # the result back afterwards instead).
      ./bake-stale-upload.patch
      # Diagnostics: VICTORY_DUMP_ON=<file> dumps every target of the next
      # frame once the file appears (with VICTORY_CAPTURE and
      # VICTORY_DUMP_TARGETS=1); VICTORY_DUMP_FULL=1 at full size.
      ./dump-on-trigger.patch
    ]
    ++ extraPatches
    ++ lib.optional freshTableStats ./fresh-table-stats.patch;
  };

  victory = cross.rustPlatform.buildRustPackage {
    pname = "victory";
    version = "0-unstable-${builtins.substring 0 7 victorySource.rev}";
    src = victorySrc;
    cargoLock.lockFile = "${victorySrc}/Cargo.lock";
    cargoBuildFlags = [ "--package" "victory" ];
    buildFeatures = lib.optional diagnostics "diagnostics";
    # mimalloc's thread-locals go through GCC's emutls, which this mingw
    # builds on mcfgthread; rustc names the libraries itself and leaves it
    # out. Static, so no DLL comes along.
    RUSTFLAGS = "-C link-arg=-L${cross.windows.mcfgthreads}/lib -C link-arg=-l:libmcfgthread.a -C link-arg=-lkernel32 -C link-arg=-lntdll";
    # Windows executables; they cannot run on the build host.
    doCheck = false;
  };

  # dxil.dll signs the translated shaders (VICTORY_DXIL); upstream finds it
  # in the Windows SDK, which a prefix does not have.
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

  wrapper = writeShellApplication {
    name = "victory";
    runtimeInputs = [ coreutils ];
    passthru = { inherit victory dxc wineRunner; };
    text = ''
      export WINEPREFIX="''${VICTORY_WINEPREFIX:-''${WINEPREFIX:-''${XDG_DATA_HOME:-$HOME/.local/share}/victory/prefix}}"
      export VICTORY_DXIL="''${VICTORY_DXIL:-Z:${lib.replaceStrings [ "/" ] [ "\\" ] "${dxc}/bin/dxil.dll"}}"
      # The 7800 XT, not the Raphael iGPU the desktop may run on. Not
      # "7800" alone: a number is read as an index, and the iGPU is a "7800X3D".
      export VICTORY_D3D12_ADAPTER="''${VICTORY_D3D12_ADAPTER:-RX 7800 XT}"

      # Upstream reads victory.toml from the current folder only.
      config="''${XDG_CONFIG_HOME:-$HOME/.config}/victory/victory.toml"
      if [ -z "''${VICTORY_CONFIG:-}" ] && [ -f "$config" ]; then
        export VICTORY_CONFIG="Z:''${config//\//\\}"
      fi

      # What upstream's scripts/play.ps1 sets; each one can be overridden (also
      # with an empty value), and VICTORY_SAFE=1 is its -Safe.
      defaults=(
        VICTORY_TEXTURE_NO_WAIT=1 VICTORY_RELAY=2 VICTORY_WIDE_BACK=1 VICTORY_CARD_REHASH_RUNS=1
        VICTORY_JOIN_COPIES=1 VICTORY_INDIRECT_WINDOW=1 VICTORY_RELAY_COPY=1 VICTORY_CARD_STEPS=2
        VICTORY_INDIRECT_BATCH=2 VICTORY_MAP_THREADS=1 VICTORY_TITLE_PRIORITIES=0 VICTORY_CARD_AWAKE=1
        VICTORY_SHOW_AFTER=1 VICTORY_AMBIENT=0.8
        # Renderer ports 5-7: the ones Belobug/VIctory-Belobug-AMD#500 found
        # working under vkd3d-proton (2 gives a black picture there).
        VICTORY_PORT_CBV=1 VICTORY_PORT_GUARD=1 VICTORY_PORT_JOURNAL=1
        # Renderer port 1: the title's 185 MB constants heap read by the card
        # where the title has it, nothing found and sent up. Needs Wine's
        # placed host import (../xbox-wine, placedHostImport): frame
        # 41.5 -> 34.6 ms, the card's wait for the CPU 12.3 -> 5.1 ms
        # (2026-11-29).
        VICTORY_PORT_CONSTANTS=1
        # Pipelines whose worker went away stay "being made" for good and cost
        # the whole wait budget every frame (#217); 50 ms bounds that.
        VICTORY_PIPELINE_WAIT_MS=50
        # What #248's play.sh adds under Wine: with it on, some characters'
        # heads are drawn without skin.
        VICTORY_LAND_ECHO=0
        # The wait for new memory to be mapped is for WDDM, which maps it later;
        # vkd3d-proton's memory is mapped when it is made. Off, a frame went
        # from about 115 to 72 ms.
        VICTORY_WAIT_RESIDENT=0
        # ./tune.patch: what a flight's compare finds changed comes down in
        # the flight's own submission instead of by a fetch after it
        # (zocram4cc/victory-linux-perf ee843f5). Frame 67 -> 61.6 ms.
        VICTORY_LAND_RING=1
        # The title's main thread waits for a GPU-written word in a Sleep(0)
        # loop; with this it sleeps on the word (8 ms at most) and frees a
        # core: p90 3-5 ms lower in six of six A/B pairs, median the same.
        VICTORY_PORT_WAITS=1
        # Shaders' writes into write-combined title memory stay on the card
        # (singlag/VIctory-Belobug-AMD, Belobug PR #477): nearly all that was
        # copied back. VICTORY_WC_CENSUS found the title touching none of it
        # in 5.5 min; frame 61.6 -> 51.4 ms. VICTORY_WC_NO_BACK=0 copies it.
        VICTORY_WC_NO_BACK=1
        # Title buffers from 64 KiB up get their host copy in video memory
        # (16 GB cards: from 4 MiB, 2 GB at most): the card compares what
        # shaders wrote and nothing is snapshotted or copied back on the CPU
        # for them. 56 copies / 925 MB -> 3,701 / 1,273 MB; frame 54.2 ->
        # 46.2 ms back to back, copying back 12.5 -> 2.2 ms.
        VICTORY_CARD_BUFFERS_MIN_KB=64
        VICTORY_CARD_BUFFERS_MB=3072
        # Title memory outside buffers (vertices, indices, constants of the
        # title's own allocator) lies in video memory the CPU fills through
        # resizable BAR instead of in shared memory the card reads over PCIe.
        # Card 42.1 -> 38.5 ms, frame 46.3 -> 42.4 ms back to back
        # (2026-11-28); ~3 GB move, video memory peaks at 15.1 of 16.4 GB with
        # nothing evicted.
        VICTORY_WINDOWS_BAR_MB=5000
        ${lib.escapeShellArgs extraDefaults}
      )
    ''
    + lib.optionalString diagnostics ''
      # A (Enter on the stand-in pad) past the title's "press A" screen, as for
      # XCL; VICTORY_KEYS= (empty) turns it off.
      defaults+=(VICTORY_D3D12_DRED=light "VICTORY_KEYS=15:Enter,25:Enter,35:Enter")
    ''
    + ''
      if [ "''${VICTORY_SAFE:-0}" = 1 ]; then
        defaults+=(VICTORY_UNDER_WIDE=0 VICTORY_LAND_ECHO=0)
      else
        defaults+=(VICTORY_THIN=1 VICTORY_JOIN_PARTS=8 VICTORY_UPLOAD_AHEAD=1)
      fi
      for kv in "''${defaults[@]}"; do
        name="''${kv%%=*}"
        [ -n "''${!name+set}" ] || export "$name=''${kv#*=}"
      done

      exec ${wineRunner}/bin/victory-wine ${victory}/bin/victory.exe "$@"
    '';
  };

  # One run the same way each time, and the world's frame times from its log
  # (bench.sh says how).
  bench = writeShellApplication {
    name = "victory-bench";
    runtimeInputs = [ coreutils gawk gnused gnugrep procps systemd ];
    text = ''
      victory=${wrapper}/bin/victory
    '' + builtins.readFile ./bench.sh;
  };
in

symlinkJoin {
  name = "victory";
  paths = [ wrapper bench ];
  inherit (wrapper) passthru;
}
