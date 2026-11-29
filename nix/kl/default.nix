# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 The kido authors
#
# Modular kl system package recipes for KidoDarwin, parameterized by target
# architecture (arm64 = strictly portable ARMv8.0-A, arm64e = Apple Silicon PAC).
{ toolchain, darwin }:

let
  inherit (toolchain)
    pkgs
    appleSdk
    nativeLd
    ;
  lib = pkgs.lib;
  swiftSources = pkgs.callPackage (pkgs.path + "/pkgs/development/compilers/swift/sources.nix") { };

  mkSet = arch:
    let
      # the system libraries a set links against, and the compiler wrappers for its arch
      x86 = arch == "x86_64";
      deps = if x86 then {
        toolchain = toolchain.darwinCrossToolchainX86_64;
        triple = "x86_64-apple-darwin20.4";
        libSystem = darwin.libSystemX86_64Build;
        libz = darwin.libzDylibX86_64Build;
        libbz2 = darwin.libbz2DylibX86_64Build;
        liblzma = darwin.liblzmaDylibX86_64Build;
        libiconv = darwin.iconvX86_64Build;
        expat = darwin.expatX86_64Build;
        libressl = darwin.libresslX86_64Build;
        sqlite = darwin.sqliteDylibX86_64Build;
        libobjc = darwin.libobjcX86_64Build;
        libcxxDylib = darwin.libcxxDylibX86_64Build;
        libcxxabiDylib = darwin.libcxxabiDylibX86_64Build;
        foundation = darwin.foundationX86_64Build;
      } else {
        toolchain = toolchain.darwinCrossToolchain;
        triple = "arm64-apple-darwin20.4";
        libSystem = darwin.libSystemArm64Build;
        libz = darwin.libzDylibArm64Build;
        libbz2 = darwin.libbz2DylibArm64eBuild;
        liblzma = darwin.liblzmaDylibArm64eBuild;
        libiconv = darwin.iconvArm64eBuild;
        expat = darwin.expatArm64eBuild;
        libressl = darwin.libresslArm64eBuild;
        sqlite = darwin.sqliteDylibArm64eBuild;
        libobjc = darwin.libobjcArm64Build;
        libcxxDylib = darwin.libcxxDylibArm64Build;
        libcxxabiDylib = darwin.libcxxabiDylibArm64Build;
        foundation = darwin.foundationArm64Build;
      };
      libffi = pkgs.callPackage ./libffi.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        inherit (pkgs) libffiReal;
      };
      libxml2 = pkgs.callPackage ./libxml2.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        libz = deps.libz;
        zlibDev = pkgs.zlib.dev;
        libiconv = deps.libiconv;
        inherit (pkgs) libxml2;
      };
      libxslt = pkgs.callPackage ./libxslt.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        libz = deps.libz;
        libiconv = deps.libiconv;
        klLibxml2 = libxml2;
        inherit (pkgs) libxslt;
      };
      libarchive = pkgs.callPackage ./libarchive.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        libz = deps.libz;
        zlibDev = pkgs.zlib.dev;
        libbz2 = deps.libbz2;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = deps.liblzma;
        xzDev = pkgs.xz.dev;
        libiconv = deps.libiconv;
        expat = deps.expat;
        libressl = deps.libressl;
        inherit (pkgs) libarchive;
      };
      libpcre2 = pkgs.callPackage ./libpcre2.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        inherit (pkgs) pcre2;
      };
      libpcre = pkgs.callPackage ./libpcre.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        inherit (pkgs) pcre;
      };
      libpcap = pkgs.callPackage ./libpcap.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        inherit (pkgs) libpcap;
      };
      libxar = pkgs.callPackage ./libxar.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        libz = deps.libz;
        zlibDev = pkgs.zlib.dev;
        libbz2 = deps.libbz2;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = deps.liblzma;
        xzDev = pkgs.xz.dev;
        libiconv = deps.libiconv;
        libressl = deps.libressl;
        klLibxml2 = libxml2;
        inherit (pkgs) xar;
      };
      libpam = pkgs.callPackage ./libpam.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        inherit (pkgs) openpam;
      };
      python3 = pkgs.callPackage ./python3.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        libSystem = deps.libSystem;
        libz = deps.libz;
        zlibDev = pkgs.zlib.dev;
        libbz2 = deps.libbz2;
        bzip2Dev = pkgs.bzip2.dev;
        liblzma = deps.liblzma;
        xzDev = pkgs.xz.dev;
        sqlite = deps.sqlite;
        klLibffi = libffi;
        inherit (pkgs) python3;
      };
      swiftRuntime = pkgs.callPackage ./swift-runtime.nix {
        inherit nativeLd appleSdk arch;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
        inherit (pkgs) llvmPackages_21 swiftPackages;
        swiftSrc = swiftSources.swift;
        swiftStringProcessingSrc = swiftSources.swift-experimental-string-processing;
        swiftVersion = swiftSources.version;
        libSystem = deps.libSystem;
        libobjc = deps.libobjc;
        libcxxDylib = deps.libcxxDylib;
        libcxxabiDylib = deps.libcxxabiDylib;
        foundation = deps.foundation;
        libz = deps.libz;
        zlibDev = pkgs.zlib.dev;
      };
      standard = pkgs.callPackage ./standard.nix {
        inherit arch libffi libxml2 python3;
        darwinCrossToolchain = deps.toolchain;
        targetTriple = deps.triple;
      };
      packagesList = [
        libffi
        libxml2
        libxslt
        libarchive
        libpcre2
        libpcre
        libpcap
        libxar
        libpam
        python3
        swiftRuntime
        standard
      ];
      catalogJson = builtins.toJSON {
        inherit arch;
        packages = map (p: p.kl // { dir = "packages/${p.kl.name}"; }) packagesList;
      };
      all = pkgs.runCommand "kido-kl-all-${arch}" {
        passthru = {
          inherit
            arch
            libffi
            libxml2
            libxslt
            libarchive
            libpcre2
            libpcre
            libpcap
            libxar
            libpam
            python3
            swiftRuntime
            standard
            ;
        };
      } ''
        mkdir -p "$out/packages"
        ${lib.concatMapStringsSep "\n" (p: ''
          ln -s "${p}" "$out/packages/${p.kl.name}"
        '') packagesList}
        cat > "$out/manifest.json" <<'EOF'
${catalogJson}
EOF
        chmod 644 "$out/manifest.json"
      '';
    in
    {
      inherit
        libffi
        libxml2
        libxslt
        libarchive
        libpcre2
        libpcre
        libpcap
        libxar
        libpam
        python3
        swiftRuntime
        standard
        all
        ;
    };
in
{
  arm64 = mkSet "arm64";
  arm64e = mkSet "arm64e";
  x86_64 = mkSet "x86_64";
}
