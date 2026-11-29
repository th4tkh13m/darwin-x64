{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    # kido's guest agent comes from th4tkh13m/kido-x64, the kido fork paired with this repo.
    kido = {
      url = "github:th4tkh13m/kido-x64/x86_64-port";
      flake = false;
    };
  };

  outputs = { self, nixpkgs, kido }:
    let
      # Build hosts. The image is the same arm64 Darwin system from either: everything in it is
      # cross-compiled to Darwin, so the host only runs the compilers and build tools. x86_64-linux
      # lets an x86_64 laptop build the image that kido then runs under QEMU TCG.
      systems = [ "aarch64-linux" "x86_64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f system);
      perSystem = system:
    let
      basePkgs = import nixpkgs { inherit system; };
      toolchain = import ./nix/toolchain { inherit basePkgs; };
      darwin = import ./nix/darwin { inherit toolchain; };
      kl = import ./nix/kl { inherit toolchain darwin; };
      image = import ./nix/image {
        inherit toolchain darwin kido;
        revision = self.rev or self.dirtyRev or "unknown";
        nixpkgsRev = nixpkgs.rev;
        lastModifiedDate = self.lastModifiedDate or "19800101000000";
      };
    in
    {
      checks = {
        virtiofs-fuzz = basePkgs.callPackage ./nix/checks/virtiofs-fuzz.nix { };
        virtiofs-unit = basePkgs.callPackage ./nix/checks/virtiofs-unit.nix { };
        virtiofs-analyze = darwin.virtiofsAnalyzeBuild;
        sbom = image.sbom;
      };

      packages = {
        default = image.image;
        inherit (image) image oci disk rootfs kc loader agent kl sbom;
        kernel = darwin.kernelArm64VirtBuild;
        kernel-x86_64 = darwin.kernelX86_64Build;
        kexts-x86_64 = darwin.kextsX86_64Build;
        metal-x86_64 = darwin.metalX86_64Build;
        libsystem-x86_64 = darwin.libSystemX86_64Build;
        basesystem-x86_64 = darwin.splitBaseSystemX86_64Minimal;
        zsh-x86_64 = darwin.zshX86_64Build;
        toybox-x86_64 = darwin.toyboxX86_64Build;
        agent-x86_64 = image.agentX86_64.agent;
        kc-x86_64 = image.kcX86_64;
        rootfs-x86_64 = image.rootfsX86_64;
        disk-x86_64 = image.diskX86_64;
        image-x86_64 = image.imageX86_64;
        # the native x86_64 image as an OCI layout: tar -C result -cf darwin-x86_64.tar . && kido load -i darwin-x86_64.tar
        oci-x86_64 = image.ociX86_64;
        # xnu-loader's BOOTX64.EFI, for an x86_64 kernel under OVMF
        loader-x86_64 = (if system == "x86_64-linux" then basePkgs else basePkgs.pkgsCross.gnu64).callPackage ./loader { arch = "x86_64"; };
        kexts = darwin.kextsArm64Build;
        metal = darwin.metalArm64Build;
        arm64e-tests = darwin.arm64eTestsBuild;
        curl = darwin.curlArm64Build;
        libressl = darwin.libresslArm64eBuild;
        sw_vers = darwin.swVersArm64Build;
        expat = darwin.expatArm64eBuild;
        libiconv = darwin.iconvArm64eBuild;
        libutil = darwin.libutilArm64eBuild;
        xcselect = darwin.xcselectArm64eBuild;
        nghttp2 = darwin.nghttp2Arm64eBuild;
        sqlite = darwin.sqliteDylibArm64eBuild;
        kl-libffi = kl.arm64.libffi;
        kl-libxml2 = kl.arm64.libxml2;
        kl-libxslt = kl.arm64.libxslt;
        kl-libarchive = kl.arm64.libarchive;
        kl-libpcre2 = kl.arm64.libpcre2;
        kl-libpcre = kl.arm64.libpcre;
        kl-libpcap = kl.arm64.libpcap;
        kl-libxar = kl.arm64.libxar;
        kl-libpam = kl.arm64.libpam;
        kl-python3 = kl.arm64.python3;
        kl-swift-runtime = kl.arm64.swiftRuntime;
        kl-standard = kl.arm64.standard;
        kl-all = kl.arm64.all;
        kl-arm64e-libffi = kl.arm64e.libffi;
        kl-arm64e-libxml2 = kl.arm64e.libxml2;
        kl-arm64e-libxslt = kl.arm64e.libxslt;
        kl-arm64e-libarchive = kl.arm64e.libarchive;
        kl-arm64e-libpcre2 = kl.arm64e.libpcre2;
        kl-arm64e-libpcre = kl.arm64e.libpcre;
        kl-arm64e-libpcap = kl.arm64e.libpcap;
        kl-arm64e-libxar = kl.arm64e.libxar;
        kl-arm64e-libpam = kl.arm64e.libpam;
        kl-arm64e-python3 = kl.arm64e.python3;
        kl-arm64e-swift-runtime = kl.arm64e.swiftRuntime;
        kl-arm64e-standard = kl.arm64e.standard;
        kl-arm64e-all = kl.arm64e.all;
        kl-x86_64-all = kl.x86_64.all;
        kl-x86_64-standard = kl.x86_64.standard;
        kl-x86_64-python3 = kl.x86_64.python3;
      };
    };
    in
    {
      checks = forAllSystems (system: (perSystem system).checks);
      packages = forAllSystems (system: (perSystem system).packages);
    };
}
