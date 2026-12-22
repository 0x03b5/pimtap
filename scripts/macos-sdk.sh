# Sourced from the repository root by packaging and AppKit tests (bash/zsh).
# Some SwiftPM linkers record the deployment floor as the SDK too. AppKit
# uses the linked SDK to select the window and control appearance.
minimum=$(plutil -extract LSMinimumSystemVersion raw Resources/Info.plist)
sdk=$(xcrun --show-sdk-version)
# Compare the Swift compilation target before overriding the linker's metadata.
# Reading minos from the finished binary alone would just check our own flag.
verify_macos_target() {
    local manifest platform target
    manifest=$(swift package dump-package) || return 1
    platform=$(plutil -extract platforms.0.platformName raw - <<< "$manifest") || return 1
    target=$(plutil -extract platforms.0.version raw - <<< "$manifest") || return 1
    if [[ "$platform" != macos || "$target" != "$minimum" ]]; then
        echo "Deployment target mismatch: SwiftPM $platform $target, Info.plist macos $minimum" >&2
        return 1
    fi
}

verify_macos_runner() {
    local expected=$1 system
    system=$(sw_vers -productVersion) || return 1
    echo "macOS $system, SDK $sdk, deployment target $minimum"
    if [[ "${system%%.*}" != "$expected" || "${sdk%%.*}" != "$expected" ]]; then
        echo "Expected macOS and SDK major version $expected" >&2
        return 1
    fi
}

macos_flags=(--sdk "$(xcrun --show-sdk-path)" -Xlinker -platform_version -Xlinker macos -Xlinker "$minimum" -Xlinker "$sdk")
