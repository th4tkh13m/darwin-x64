add_kext_bundle(PDX86PlatformExpert INFO_PLIST Info.plist KERNEL_PRIVATE
    BUNDLE_IDENTIFIER sh.kido.kext.PDX86PlatformExpert BUNDLE_VERSION 1.0.0)

target_sources(PDX86PlatformExpert PRIVATE
    PDX86PlatformExpert.cpp
)

install(TARGETS PDX86PlatformExpert DESTINATION System/Library/Extensions COMPONENT BaseSystem)
