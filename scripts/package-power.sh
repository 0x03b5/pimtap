# Sourced by package.sh after staging the app. Default builds never install a daemon.
if [[ -n ${PIMTAP_LID_HOST:-} ]]; then
    # Opt in only after testing this hardware/OS pair. Notarize before distributing.
    [[ "$PIMTAP_LID_HOST" =~ '^Mac[A-Za-z0-9]+,[0-9]+@[0-9]+\.[0-9]+\.[0-9]+$' ]] || exit 1
    [[ ${PIMTAP_SIGN_IDENTITY:-} == 'Developer ID Application: '* ]] || exit 1
    /usr/bin/swift build -c release --product PimTapLidService "${macos_flags[@]}"
    helper_bin=$(/usr/bin/swift build -c release --show-bin-path "${macos_flags[@]}")
    xcrun vtool -show-build "$helper_bin/PimTapLidService" | awk -v minimum="$minimum" -v sdk="$sdk" '
        $1 == "minos" { floorOK = ($2 == minimum) }
        $1 == "sdk" { sdkOK = ($2 == sdk) }
        END { exit !(floorOK && sdkOK) }
    '
    service=org.pimtap.app.lid
    mkdir -p "$contents/Library/LaunchDaemons" "$contents/Library/HelperTools"
    tool="$contents/Library/HelperTools/PimTapLidService"
    install -m 755 "$helper_bin/PimTapLidService" "$tool"
    daemon="$contents/Library/LaunchDaemons/$service.plist"
    plutil -create xml1 "$daemon"
    plutil -insert Label -string "$service" "$daemon"
    plutil -insert BundleProgram -string Contents/Library/HelperTools/PimTapLidService "$daemon"
    plutil -insert MachServices -json '{"org.pimtap.app.lid":true}' "$daemon"
    plutil -insert RunAtLoad -bool YES "$daemon"
    plutil -insert KeepAlive -bool YES "$daemon"
    plutil -insert EnvironmentVariables -json '{}' "$daemon"
    plutil -insert EnvironmentVariables.PIMTAP_LID_HOST -string "$PIMTAP_LID_HOST" "$daemon"
    plutil -insert PimTapLidHost -string "$PIMTAP_LID_HOST" "$contents/Info.plist"
    plutil -lint "$daemon" "$contents/Info.plist"
    /usr/bin/codesign --force --identifier "$service" --options runtime --timestamp --sign "$PIMTAP_SIGN_IDENTITY" "$tool"
    /usr/bin/codesign --force --options runtime --timestamp --sign "$PIMTAP_SIGN_IDENTITY" "$app"
else
    /usr/bin/codesign --force --sign - --timestamp=none "$app"
fi
