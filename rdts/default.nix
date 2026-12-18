# AMD Radeon Developer Tool Suite (Radeon GPU Profiler, GPU Analyzer, Memory Visualizer, ...):
# the official Linux tarball from GPUOpen with its own Qt 6, patched to run on NixOS. Not in
# nixpkgs. RGP reads the .rgp captures RADV writes (MESA_VK_TRACE=rgp): instruction timing,
# wavefront occupancy, per-event durations.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  libGL,
  libxkbcommon,
  fontconfig,
  freetype,
  dbus,
  glib,
  zlib,
  zstd,
  krb5,
  wayland,
  libdrm,
  vulkan-loader,
  libx11,
  libxcb,
  libxext,
  libxrender,
  libxi,
  libxfixes,
  libxrandr,
  libxcursor,
  libice,
  libsm,
  libxcb-wm,
  libxcb-image,
  libxcb-keysyms,
  libxcb-render-util,
  libxcb-cursor,
}:

let
  # what Qt opens with dlopen at run time (autoPatchelf only sees DT_NEEDED)
  runtimeLibs = lib.makeLibraryPath [ dbus libGL libxkbcommon vulkan-loader wayland fontconfig freetype ];
in
stdenv.mkDerivation rec {
  pname = "radeon-developer-tool-suite";
  version = "2026-10-02-1872";
  src = fetchurl {
    url = "https://gpuopen.com/download/RadeonDeveloperToolSuite-${version}.tgz";
    sha256 = "0bghz71wwy5cg5cl91zdwlahw9a49jgrc22n0qrzc15grkblg5hl";
  };
  nativeBuildInputs = [ autoPatchelfHook makeWrapper ];
  buildInputs = [
    stdenv.cc.cc.lib libGL libxkbcommon fontconfig freetype dbus glib zlib zstd krb5 wayland
    libdrm vulkan-loader
    libx11 libxcb libxext libxrender libxi libxfixes libxrandr libxcursor libice libsm
    libxcb-wm libxcb-image libxcb-keysyms libxcb-render-util libxcb-cursor
  ];
  # Qt plugins for platforms this machine does not use (eglfs, linuxfb, vnc, ...) want libraries
  # nothing here provides; the xcb and wayland ones do resolve.
  autoPatchelfIgnoreMissingDeps = true;
  dontBuild = true;
  installPhase = ''
    mkdir -p $out/opt $out/bin
    cp -r . $out/opt/rdts
    for t in RadeonGPUProfiler RadeonGPUAnalyzer RadeonMemoryVisualizer RadeonRaytracingAnalyzer RadeonDeveloperPanel; do
      [ -e "$out/opt/rdts/$t" ] && makeWrapper "$out/opt/rdts/$t" "$out/bin/$t" \
        --prefix LD_LIBRARY_PATH : "$out/opt/rdts/lib:${runtimeLibs}"
    done
    ln -s RadeonGPUProfiler $out/bin/rgp
  '';
  meta = {
    description = "AMD Radeon Developer Tool Suite (RGP, RGA, RMV, RRA)";
    homepage = "https://gpuopen.com/rdts/";
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
  };
}
