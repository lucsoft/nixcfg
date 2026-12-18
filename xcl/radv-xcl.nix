# RADV alone (Mesa's Vulkan driver for AMD), with radv-bo-cache.patch: command-buffer BOs (IB and
# upload) a pool recreate frees stay mapped in a small LRU and are handed out again, instead of
# munmap + mmap under mmap_lock each time. RADV_BO_CACHE_MB caps it (default 256, 0 = off);
# RADV_BO_CACHE_STATS=1 prints hits/misses when the device is destroyed.
# No Gallium, no LLVM (RADV uses ACO), no layers: only lib/libvulkan_radeon.so and its ICD json
# (share/vulkan/icd.d/radeon_icd.x86_64.json, the path the nixpkgs mesa has, so it drops in).
# Build env (compilers, libdrm, wayland, ...) from the nixpkgs mesa derivation passed in.
{
  lib,
  stdenv,
  fetchzip,
  mesa,
  # The Mesa release the stack ran (tools/stack.nix, stack.env 2026-12-03) and the patch was
  # measured on; mesa.src would follow nixpkgs-unstable (26.3.2 by now).
  version ? "26.3.1",
  srcHash ? "sha256-wOftyyAhQT/gtCZrmVPnqkSPvUKJlSExTe0++5MZj44=",
}:
stdenv.mkDerivation {
  pname = "radv-xcl";
  inherit version;
  src = fetchzip {
    url = "https://gitlab.freedesktop.org/api/v4/projects/mesa%2Fmesa/repository/archive.tar.gz?sha=mesa-${version}";
    hash = srcHash;
  };
  patches = [ ./radv-bo-cache.patch ];
  # keep .symtab: the BO cache's destroyed-busy report gives frames as <lib>+<offset>, resolved
  # with nm/addr2line against this library (static functions have no dynamic symbol)
  dontStrip = true;

  inherit (mesa) nativeBuildInputs buildInputs;
  # meson.build's python scripts start with #!/usr/bin/env python3
  postPatch = ''
    patchShebangs .
  '';

  mesonBuildType = "release";
  # nixpkgs turns every auto feature on (libva, glvnd, ... need Gallium/GLX); auto as in a plain
  # meson setup, the configuration the patch was measured with.
  mesonAutoFeatures = "auto";
  mesonFlags = [
    "--sysconfdir=/etc"
    "-Db_ndebug=true"
    "-Dplatforms=x11,wayland"
    "-Dgallium-drivers="
    "-Dvulkan-drivers=amd"
    "-Dvulkan-layers="
    "-Dllvm=disabled"
    "-Damdgpu-virtio=true"
    "-Dvideo-codecs=all"
    "-Dglx=disabled"
    "-Degl=disabled"
    "-Dgbm=disabled"
    "-Dopengl=false"
    "-Dgles1=disabled"
    "-Dgles2=disabled"
    "-Dvalgrind=disabled"
    "-Dtools="
    "-Dbuild-tests=false"
  ];

  # The loader takes the ICD json's library_path as is: point it at this output.
  postInstall = ''
    test -f $out/lib/libvulkan_radeon.so
    test -f $out/share/vulkan/icd.d/radeon_icd.x86_64.json
    grep -q "$out/lib/libvulkan_radeon.so" $out/share/vulkan/icd.d/radeon_icd.x86_64.json
  '';

  meta = {
    description = "RADV from Mesa ${version} with a command-buffer BO cache, for XCL";
    platforms = [ "x86_64-linux" ];
    license = lib.licenses.mit;
  };
}
