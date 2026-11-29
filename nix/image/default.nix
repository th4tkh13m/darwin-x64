# The container image: the arm64 base system without a console login, the frameworks command-line
# tools link most, kido-agent, the release KC, and xnu-loader's arm64-virt EFI app on the ESP.
{ toolchain, darwin, kido, revision, nixpkgsRev, lastModifiedDate }:

let
  inherit (toolchain) pkgs;
  inherit (darwin)
    kernelSource
    certificatesBundleBuild
    coreServicesArm64Build
    curlArm64Build
    expatArm64eBuild
    iconvArm64eBuild
    kernelArm64VirtBuild
    kextsArm64Build
    libSystemArm64Build
    libeditArm64Build
    libresslArm64eBuild
    libzDylibArm64Build
    libbz2DylibArm64eBuild
    liblzmaDylibArm64eBuild
    libutilArm64eBuild
    metalArm64Build
    ncursesDylibArm64Build
    nghttp2Arm64eBuild
    securityArm64Build
    sqliteDylibArm64eBuild
    splitBaseSystemArm64VirtMinimalRelease
    swVersArm64Build
    systemConfigurationArm64Build
    toyboxArm64Build
    xcselectArm64eBuild
    zshArm64Build
    kernelX86_64Build
    kextsX86_64Build
    libSystemX86_64Build
    splitBaseSystemX86_64Minimal
    zshX86_64Build
    toyboxX86_64Build
    iconvX86_64Build
    metalX86_64Build
    metalSmokeX86_64Build
    libzDylibX86_64Build
    libbz2DylibX86_64Build
    liblzmaDylibX86_64Build
    libutilX86_64Build
    expatX86_64Build
    sqliteDylibX86_64Build
    nghttp2X86_64Build
    libresslX86_64Build
    systemConfigurationX86_64Build
    curlX86_64Build
    securityX86_64Build
    coreServicesX86_64Build
    swVersX86_64Build
    xcselectX86_64Build
    ncursesDylibX86_64Build
    libeditX86_64Build
    ;
  agent = pkgs.callPackage ./agent.nix {
    inherit kido;
    inherit (toolchain) darwinCrossToolchain appleSdk;
    libSystem = libSystemArm64Build;
  };
  klBin = pkgs.callPackage ./kl.nix {
    inherit kido;
    inherit (toolchain) darwinCrossToolchain appleSdk;
    libSystem = libSystemArm64Build;
  };
  # the commit time, RFC 3339 in UTC
  created = with pkgs.lib; let d = lastModifiedDate; in
    "${substring 0 4 d}-${substring 4 2 d}-${substring 6 2 d}T${substring 8 2 d}:${substring 10 2 d}:${substring 12 2 d}Z";
  pinned = {
    curl = curlArm64Build;
    expat = expatArm64eBuild;
    libiconv = iconvArm64eBuild;
    libutil = libutilArm64eBuild;
    nghttp2 = nghttp2Arm64eBuild;
    sqlite = sqliteDylibArm64eBuild;
  };
  sbomSet = pkgs.callPackage ./sbom.nix {
    inherit kido revision nixpkgsRev created pinned;
    agent = agent.agent;
    kl = klBin.kl;
    libressl = libresslArm64eBuild;
    xcselect = xcselectArm64eBuild;
    swVers = swVersArm64Build;
    gnuEfiVersion = loaderPkgs.gnu-efi.version;
    llvmVersion = pkgs.llvmPackages_21.llvm.version;
  };
  notices = pkgs.callPackage ./notices.nix {
    inherit kido revision nixpkgsRev pinned;
    agent = agent.agent;
    kl = klBin.kl;
    libressl = libresslArm64eBuild;
    inherit (sbomSet) versionsJson;
  };
  # every image has this root filesystem uuid: uuid5 of https://github.com/kido-sh/darwin#root
  rootUUID = "260a2575-f263-5945-9d65-ddf2d4e215b2";
  loaderPkgs = pkgs.pkgsCross.aarch64-multiplatform;
  # xnu-loader as an arm64 Linux Image, for boot loaders that take a kernel (QEMU -kernel, VZLinuxBootLoader)
  loader = loaderPkgs.callPackage ../../loader/kernel/arm64.nix { platform = "generic"; };
  # the EFI application on the ESP
  xnuLoaderArm64 = loaderPkgs.callPackage ../../loader { arch = "aarch64"; platform = "qemuvirt"; };
  kcArm64ReleaseBuild = pkgs.callPackage ../toolchain/kc-arm64.nix {
    kernel = kernelArm64VirtBuild;
    inherit kernelSource;
    kexts = kextsArm64Build;
    kcTools = pkgs.callPackage ../../kc-tools { };
  };
  # SystemConfiguration for what links it, without configd, its plugins or ipconfig: a container's
  # address comes from its boot-args, and IPConfiguration would take en0 over with DHCP
  systemConfigurationNoConfigdArm64 = pkgs.runCommand "kido-systemconfiguration-no-configd-0.1" { } ''
    cp -a ${systemConfigurationArm64Build} $out
    chmod -R u+w $out
    rm -f $out/System/Library/LaunchDaemons/com.apple.configd.plist
    rm -r $out/usr/libexec/configd $out/usr/sbin/ipconfig $out/System/Library/SystemConfiguration
  '';
  # launchd's container settings: any uid, with or without a passwd entry, uses the system
  # bootstrap namespace, as no login session ever starts a per-user launchd in a container;
  # /tmp survives a restart and a commit, as in a container's writable layer
  containerLaunchdSettings = pkgs.runCommand "kido-container-launchd-settings-0.1" { } ''
    mkdir -p $out/private/var/db
    touch $out/private/var/db/.launchd_no_per_user $out/private/var/db/.launchd_keep_tmp
  '';
  # Default kl repository configuration and production 2-of-3 TUF root bootstrap.
  # os_version and os_build are left unset so kl reads ProductVersion and
  # ProductBuildVersion from SystemVersion.plist as a single source of truth,
  # and arch is detected from hw.optional.arm.FEAT_PAuth.
  klConfig = pkgs.runCommand "kido-kl-config-0.1" { nativeBuildInputs = [ pkgs.python3 ]; } ''
    mkdir -p $out/etc/kl
    install -m 644 ${./kl-root.1.json} $out/etc/kl/root.1.json
    python3 - "$out/etc/kl/root.1.json" <<'PY'
import json, os, sys

path = sys.argv[1]
st = os.lstat(path)
if os.path.islink(path) or st.st_size == 0 or st.st_size > 256 * 1024:
    raise SystemExit(f"ERROR: invalid kl root file size or type: {path} ({st.st_size} bytes)")
doc = json.loads(open(path, encoding="utf-8").read())
if doc.get("schema") != "kido-kl-root-envelope-v1":
    raise SystemExit(f"ERROR: unexpected kl root schema: {doc.get('schema')!r}")
sigs = doc.get("signatures")
if not isinstance(sigs, list) or len(sigs) == 0:
    raise SystemExit("ERROR: kl root envelope has no signatures")
if not isinstance(doc.get("payload"), str) or not doc["payload"]:
    raise SystemExit("ERROR: kl root envelope has empty payload")
PY
    cat > $out/etc/kl.conf <<'EOF'
repo = https://kl.kido.sh
kl_version = v1
channel = latest
root_bootstrap = /etc/kl/root.1.json
EOF
    chmod 644 $out/etc/kl.conf
  '';
  # no console login: a container is driven through its own agent, and without a console UART
  # (Virtualization.framework) the login's zsh spins in the console path and blocks shutdown
  containerBaseSystemArm64 = pkgs.runCommand "kido-basesystem-arm64-virt-container-0.1" { } ''
    cp -a ${splitBaseSystemArm64VirtMinimalRelease} $out
    chmod -R u+w $out
    rm $out/System/Library/LaunchDaemons/sh.kido.console-login.plist $out/usr/libexec/kido-console-login
    # libSystem's build-time staging for launchd and launchctl: XPC headers and static archives
    rm -r $out/pd-xpc-dev
  '';
  # the minimal release plus the frameworks command-line tools link most (adb: Security; curl:
  # SystemConfiguration; anything with gettext: CoreServices), for running macOS CLIs in a VM
  rootfs = pkgs.callPackage ./rootfs.nix {
    baseSystem = containerBaseSystemArm64;
    extraPackages = [
      zshArm64Build iconvArm64eBuild toyboxArm64Build
      securityArm64Build systemConfigurationNoConfigdArm64 coreServicesArm64Build metalArm64Build
      libzDylibArm64Build libbz2DylibArm64eBuild liblzmaDylibArm64eBuild libutilArm64eBuild
      xcselectArm64eBuild swVersArm64Build
      ncursesDylibArm64Build libeditArm64Build curlArm64Build
      nghttp2Arm64eBuild expatArm64eBuild sqliteDylibArm64eBuild
      certificatesBundleBuild containerLaunchdSettings klConfig
      agent.root klBin.root
      libresslArm64eBuild
    ];
    inherit notices;
  };
  disk = pkgs.callPackage ./disk.nix {
    inherit rootfs;
    kc = kcArm64ReleaseBuild;
    xnuLoader = xnuLoaderArm64;
    efiBinary = "BOOTAA64.EFI";
    espMB = 64;
    # an 8 GiB disk: the GPT's 1 MiB at each end, the ESP and the root
    rootMB = 8126;
    bootArgs = "serial=3 kido_rtc_wait=5 kido_rtc_delay=0 kido_quiet_wait=0";
    inherit rootUUID;
    # uuid5 of https://github.com/kido-sh/darwin#disk, #esp, #esp-volume and #hash-seed
    diskGUID = "da60a1e3-7a76-5799-a44a-22428bf733df";
    espGUID = "3eacb7ee-b798-5edd-8fd9-d73e6d9772c3";
    espVolumeId = "ac6a907e";
    hashSeed = "27d20f07-54f7-5b53-a57d-35cb5beb21f3";
  };
  image = pkgs.callPackage ./bake.nix {
    kc = kcArm64ReleaseBuild;
    inherit loader disk rootUUID created;
  };
  oci = pkgs.callPackage ./oci.nix { inherit image created revision; };

  # ---- the native x86_64 image: x86_64 XNU and userland, booted by OVMF from the ESP ----
  agentX86_64 = pkgs.callPackage ./agent.nix {
    inherit kido;
    inherit (toolchain) appleSdk;
    darwinCrossToolchain = toolchain.darwinCrossToolchainX86_64;
    libSystem = libSystemX86_64Build;
    arch = "x86_64";
  };
  klBinX86_64 = pkgs.callPackage ./kl.nix {
    inherit kido;
    inherit (toolchain) appleSdk;
    darwinCrossToolchain = toolchain.darwinCrossToolchainX86_64;
    libSystem = libSystemX86_64Build;
    arch = "x86_64";
  };
  # kl on the native x86_64 image. kl.kido.sh has no x86_64 packages, so the image trusts its own
  # root (kl-root-x86_64.1.json, public keys only; scripts/kl-x86_64-repo.sh makes it and the
  # repository it signs). Roots come only from the primary repo, the local file:// one here, which
  # holds just that root; packages come from the mirror, the host as kido's QEMU containers reach
  # it (scripts/kl-x86_64-repo.sh serve), or wherever the repository is published.
  klConfigX86_64 = pkgs.runCommand "kido-kl-config-x86_64-0.1" { } ''
    install -Dm644 ${./kl-root-x86_64.1.json} $out/etc/kl/root.1.json
    install -Dm644 ${./kl-root-x86_64.1.json} $out/private/var/db/kl/repo/v1/root.1.json
    cat > $out/etc/kl.conf <<'KLCONF'
repo = file:///private/var/db/kl/repo
mirror = http://10.0.2.2:8088
kl_version = v1
channel = latest
root_bootstrap = /etc/kl/root.1.json
KLCONF
    chmod 644 $out/etc/kl.conf
  '';
  xnuLoaderX86_64 = (if pkgs.stdenv.hostPlatform.isx86_64 then pkgs else pkgs.pkgsCross.gnu64).callPackage ../../loader { arch = "x86_64"; };
  kcX86_64 = pkgs.callPackage ../toolchain/kc-arm64.nix {
    pname = "kido-kc-x86_64";
    kernel = kernelX86_64Build;
    inherit kernelSource;
    kexts = kextsX86_64Build;
    kcTools = pkgs.callPackage ../../kc-tools { };
    kcBase = "";
    kexts' = [
      "PDX86PlatformExpert" "IOPCIFamily" "corecrypto" "pthread" "amfi" "Sandbox" "PDEcamPCI"
      "IOStorageFamily" "ext4" "AppleFileSystemDriver" "Ext4FileSystemDriver"
      "IOVirtIOFamily" "IONetworkingFamily" "IOVirtIOBlock" "IOVirtIONet" "VirtioFS" "VirtioMetal"
      "PDWatchdog" "PDDiskImages2" "PDLifs" "PDKeyStore"
    ];
  };
  systemConfigurationNoConfigdX86_64 = pkgs.runCommand "kido-systemconfiguration-no-configd-x86_64-0.1" { } ''
    cp -a ${systemConfigurationX86_64Build} $out
    chmod -R u+w $out
    rm -f $out/System/Library/LaunchDaemons/com.apple.configd.plist
    rm -r $out/usr/libexec/configd $out/usr/sbin/ipconfig $out/System/Library/SystemConfiguration
  '';
  containerBaseSystemX86_64 = pkgs.runCommand "kido-basesystem-x86_64-container-0.1" { } ''
    cp -a ${splitBaseSystemX86_64Minimal} $out
    chmod -R u+w $out
    rm -f $out/System/Library/LaunchDaemons/sh.kido.console-login.plist $out/usr/libexec/kido-console-login
    rm -rf $out/pd-xpc-dev
  '';
  rootfsX86_64 = pkgs.callPackage ./rootfs.nix {
    baseSystem = containerBaseSystemX86_64;
    extraPackages = [
      zshX86_64Build toyboxX86_64Build iconvX86_64Build metalX86_64Build metalSmokeX86_64Build
      securityX86_64Build systemConfigurationNoConfigdX86_64 coreServicesX86_64Build
      libzDylibX86_64Build libbz2DylibX86_64Build liblzmaDylibX86_64Build libutilX86_64Build
      xcselectX86_64Build swVersX86_64Build
      ncursesDylibX86_64Build libeditX86_64Build curlX86_64Build
      nghttp2X86_64Build expatX86_64Build sqliteDylibX86_64Build
      libresslX86_64Build
      certificatesBundleBuild containerLaunchdSettings klConfigX86_64
      agentX86_64.root klBinX86_64.root
    ];
    inherit notices;
  };
  diskX86_64 = pkgs.callPackage ./disk.nix {
    rootfs = rootfsX86_64;
    kc = kcX86_64;
    xnuLoader = xnuLoaderX86_64;
    efiBinary = "BOOTX64.EFI";
    espMB = 64;
    rootMB = 8126;
    # kido adds the per-boot ones through QEMU's fw_cfg (opt/sh.kido/boot-args); no NVRAM driver
    # to wait for on x86_64
    # intcpumax=0: IOPCIFamily keeps every MSI vector at or below 0xff, where the platform expert
    # (which targets the boot processor) delivers them
    bootArgs = "serial=3 kido_rtc_wait=5 kido_rtc_delay=0 kido_quiet_wait=0 kido_nvram_wait=0 intcpumax=0";
    inherit rootUUID;
    diskGUID = "da60a1e3-7a76-5799-a44a-22428bf733df";
    espGUID = "3eacb7ee-b798-5edd-8fd9-d73e6d9772c3";
    espVolumeId = "ac6a907e";
    hashSeed = "27d20f07-54f7-5b53-a57d-35cb5beb21f3";
  };
  imageX86_64 = pkgs.callPackage ./bake.nix {
    kc = kcX86_64;
    loader = xnuLoaderX86_64;
    loaderFile = "${xnuLoaderX86_64}/img/EFI/BOOT/BOOTX64.EFI";
    extraLabels = '',"sh.kido.arch":"x86_64"'';
    disk = diskX86_64;
    inherit rootUUID created;
  };

in
{
  inherit loader rootfs disk image oci notices;
  inherit (agent) agent;
  inherit (klBin) kl;
  inherit (sbomSet) sbom versionsJson;
  kc = kcArm64ReleaseBuild;
  inherit agentX86_64 kcX86_64 rootfsX86_64 diskX86_64 imageX86_64;
  ociX86_64 = pkgs.callPackage ./oci.nix { image = imageX86_64; inherit created revision; ociArch = "amd64"; };
}
