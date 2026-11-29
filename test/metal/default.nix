# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# kido-metal-smoke (metal_smoke.c) for one architecture, installed as /usr/libexec/kido-metal-smoke.
{ stdenv
, lib
, darwinCrossToolchain
, nativeLd
, libSystem
, libobjc
, foundation
, metal
, targetTriple ? "arm64-apple-darwin20.4"
, arch ? "arm64"
, appleSdk
}:

stdenv.mkDerivation {
  pname = "kido-metal-smoke";
  version = "1";
  src = lib.fileset.toSource {
    root = ./.;
    fileset = ./metal_smoke.c;
  };

  dontConfigure = true;

  buildPhase = ''
    runHook preBuild
    SDK="${appleSdk}/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk"
    ${darwinCrossToolchain}/bin/${targetTriple}-clang -arch ${arch} -isysroot "$SDK" -O1 \
      -I${libobjc}/usr/include -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-stack-protector \
      -fuse-ld=${nativeLd}/bin/ld -nostdlib -L${libSystem}/usr/lib \
      -Wl,-dylib_file,/usr/lib/system/libdyld.dylib:${libSystem}/usr/lib/system/libdyld.dylib \
      -Wl,-dylinker_install_name,/usr/lib/dyld -Wl,-platform_version,macos,26.5,26.5 \
      -L${libobjc}/usr/lib -L${foundation}/usr/lib -L${metal}/usr/lib \
      -lSystem -lobjc -lFoundation -lMetal -o kido-metal-smoke metal_smoke.c
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 kido-metal-smoke $out/usr/libexec/kido-metal-smoke
    runHook postInstall
  '';

  dontFixup = true;
}
