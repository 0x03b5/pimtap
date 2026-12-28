# Sourced by package.sh. Sign the nested extension before the containing app.
package_finder_extension() {
    local plugin="$contents/PlugIns/PimTapFinder.appex" domain="$identifier.finder-language"
    local plist="$plugin/Contents/Info.plist" entitlement="$stage/Finder.entitlements"
    local resources="$plugin/Contents/Resources" binary="$plugin/Contents/MacOS/PimTapFinder"
    local worker="$plugin/Contents/XPCServices/PimTapFinderActions.xpc"
    local service="$worker/Contents/Info.plist" executable="$worker/Contents/MacOS/PimTapFinderActions"
    local lang folder field suffix program finder_bin
    /usr/bin/swift build -c release --product PimTapFinder "${macos_flags[@]}"
    /usr/bin/swift build -c release --product PimTapFinderActions "${macos_flags[@]}"
    finder_bin=$(/usr/bin/swift build -c release --show-bin-path "${macos_flags[@]}")
    mkdir -p "$plugin/Contents/MacOS" "$resources/Templates"
    install -m 755 "$finder_bin/PimTapFinder" "$binary"
    install -m 644 Resources/Finder/Info.plist "$plist"
    plutil -insert CFBundleIdentifier -string "$identifier.finder" "$plist"
    plutil -insert CFBundleName -string "$name" "$plist"
    plutil -insert CFBundleDisplayName -string "$name" "$plist"
    plutil -insert PimTapFinderLanguageDomain -string "$domain" "$plist"
    for field in CFBundleVersion CFBundleShortVersionString LSMinimumSystemVersion; do
        plutil -insert "$field" -string "$(plutil -extract "$field" raw "$contents/Info.plist")" "$plist"
    done
    for lang in en zh-Hans; do
        folder="$resources/$lang.lproj"
        mkdir -p "$folder"
        install -m 644 "$contents/Resources/$lang.lproj/Localizable.strings" "Resources/Finder/$lang.lproj/InfoPlist.strings" "$folder/"
        plutil -lint "$folder/Localizable.strings" "$folder/InfoPlist.strings"
    done
    for suffix in docx xlsx pptx; do
        install -m 644 "Sources/FinderSupport/Templates/Blank.$suffix" "$resources/Templates/"
        /usr/bin/unzip -tqq "$resources/Templates/Blank.$suffix"
    done
    # Private, per-application XPC. There is no launch agent or global Mach service.
    mkdir -p "$worker/Contents/MacOS"
    install -m 755 "$finder_bin/PimTapFinderActions" "$executable"
    install -m 644 "$plist" "$service"
    plutil -remove NSExtension "$service"
    plutil -replace CFBundleIdentifier -string "$identifier.finder.actions" "$service"
    plutil -replace CFBundleExecutable -string PimTapFinderActions "$service"
    plutil -insert XPCService -json '{"ServiceType":"Application","RunLoopType":"dispatch_main"}' "$service"
    ditto "$resources" "$worker/Contents/Resources"
    plutil -create xml1 "$entitlement"
    plutil -insert 'com\.apple\.security\.app-sandbox' -bool YES "$entitlement"
    plutil -insert 'com\.apple\.security\.files\.user-selected\.read-write' -bool YES "$entitlement"
    plutil -insert 'com\.apple\.security\.temporary-exception\.shared-preference\.read-only' -json "[\"$domain\"]" "$entitlement"
    plutil -lint "$plist" "$service" "$entitlement"
    for program in "$binary" "$executable"; do
        xcrun vtool -show-build "$program" | awk -v minimum="$minimum" -v sdk="$sdk" '
            $1 == "minos" { floorOK = ($2 == minimum) }
            $1 == "sdk" { sdkOK = ($2 == sdk) }
            END { exit !(floorOK && sdkOK) }
        '
    done
    if [[ -n ${PIMTAP_LID_HOST:-} ]]; then
        codesign --force --options runtime --timestamp --sign "$PIMTAP_SIGN_IDENTITY" "$worker"
        codesign --force --options runtime --timestamp --entitlements "$entitlement" --sign "$PIMTAP_SIGN_IDENTITY" "$plugin"
    else
        sign_local_component "$worker" "$identifier.finder.actions" --options runtime
        sign_local_component "$plugin" "$identifier.finder" --options runtime --entitlements "$entitlement"
    fi
    codesign --verify --strict --deep "$plugin"
    /bin/unlink "$entitlement"
}
package_finder_extension
