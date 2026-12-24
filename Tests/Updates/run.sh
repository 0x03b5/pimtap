#!/bin/zsh
# Isolate test keys, bundles and the build cache from real installations.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/PimTap update.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
cp -R Package.swift LICENSE Resources Sources Tests scripts "$work/"
# The public icon generator reads the published artwork from docs.
mkdir "$work/docs" "$work/Plugins"
cp docs/PimTap.png "$work/docs/"
cp -R Plugins/Logic "$work/Plugins/"
mkdir "$work/build"
for archive in build/Sparkle-*.tar.xz(N); do cp "$archive" "$work/build/"; done
cd "$work"
export PIMTAP_DSYM_DIR="$work/symbols"
unset PIMTAP_UPDATE_PRIVATE_KEY PIMTAP_UPDATE_REPOSITORY PIMTAP_UPDATE_PUBLIC_KEY
(
    source scripts/update-config.sh
    [[ "$repo" == 0x03b5/pimtap && "$key" =~ '^[A-Za-z0-9+/]{43}=$' ]]
    [[ $(update_feed_name arm64) == appcast.xml && $(update_feed_name x86_64) == appcast-x86_64.xml ]]
)
(
    export PIMTAP_UPDATE_REPOSITORY=off
    source scripts/update-config.sh
    [[ -z "$repo$key" ]]
)
export PIMTAP_UPDATE_PUBLIC_KEY=$(swift -e '
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: "test-key"))
print(key.publicKey.rawRepresentation.base64EncodedString())')
if PIMTAP_UPDATE_REPOSITORY=0x03b5/pimtap ./scripts/package.sh --release; then exit 1; fi
export PIMTAP_UPDATE_REPOSITORY=sample/PimTap
if PIMTAP_UPDATE_REPOSITORY=sample/../other ./scripts/package.sh --release; then exit 1; fi
# Exercise both release types even if the checkout currently represents a beta.
if plutil -extract PimTapPrerelease raw Resources/Info.plist >/dev/null 2>&1; then
    plutil -remove PimTapPrerelease Resources/Info.plist
fi
./scripts/package.sh
dev="build/PimTap Dev.app"
devplist="$dev/Contents/Info.plist"
[[ $(plutil -extract CFBundleIdentifier raw "$devplist") == org.pimtap.app.dev ]]
[[ $(plutil -extract CFBundleDisplayName raw "$devplist") == 'PimTap Dev' ]]
[[ ! -e build/PimTap.app && ! -e "$dev/Contents/Frameworks/Sparkle.framework" ]]
if plutil -extract SUFeedURL raw "$devplist" >/dev/null 2>&1; then exit 1; fi
./scripts/package.sh --release
codesign --verify --deep --strict "$dev"
app=build/PimTap.app
plist="$app/Contents/Info.plist"
for host in "$dev" "$app"; do
    id=$(plutil -extract CFBundleIdentifier raw "$host/Contents/Info.plist")
    finder="$host/Contents/PlugIns/PimTapFinder.appex/Contents"
    worker="$finder/XPCServices/PimTapFinderActions.xpc/Contents"
    [[ $(plutil -extract CFBundleIdentifier raw "$finder/Info.plist") == "$id.finder" ]]
    [[ $(plutil -extract CFBundleIdentifier raw "$worker/Info.plist") == "$id.finder.actions" ]]
    [[ $(plutil -extract NSExtension.NSExtensionPointIdentifier raw "$finder/Info.plist") == com.apple.FinderSync ]]
    [[ $(plutil -extract XPCService.ServiceType raw "$worker/Info.plist") == Application ]]
    for bundle in "$finder" "$worker"; do
        [[ $(plutil -extract PimTapFinderLanguageDomain raw "$bundle/Info.plist") == "$id.finder-language" ]]
        for lang in en zh-Hans; do
            cmp "$bundle/Resources/$lang.lproj/Localizable.strings" "$host/Contents/Resources/$lang.lproj/Localizable.strings"
            cmp "$bundle/Resources/$lang.lproj/InfoPlist.strings" "Resources/Finder/$lang.lproj/InfoPlist.strings"
        done
        python3 Tests/Finder/templates.py "$bundle/Resources/Templates"
    done
done
tag="v$(plutil -extract CFBundleShortVersionString raw "$plist")"
arch=$(lipo -archs "$app/Contents/MacOS/PimTap")
feed=appcast.xml
if [[ $arch == x86_64 ]]; then feed=appcast-x86_64.xml; fi
[[ $(plutil -extract SUFeedURL raw "$plist") == "https://github.com/sample/PimTap/releases/latest/download/$feed" ]]
[[ $(plutil -extract SUEnableAutomaticChecks raw "$plist") == false ]]
[[ $(plutil -extract SUScheduledCheckInterval raw "$plist") == 86400 ]]
cmp build/Sparkle/LICENSE "$app/Contents/Resources/Sparkle-LICENSE"
otool -L "$app/Contents/MacOS/PimTap" | grep -F '@rpath/Sparkle.framework/'
# Exercise the actual updater's startup against the packaged metadata. No network check.
probe=build/Probe.app/Contents
mkdir -p "$probe/MacOS"
cp "$plist" "$probe/Info.plist"
plutil -replace CFBundleIdentifier -string "org.pimtap.update-test.$(uuidgen)" "$probe/Info.plist"
swift scripts/embed-localization.swift Sources/PimTapKit/Platform/AppUpdates.swift > build/EmbeddedStrings.swift
swiftc Sources/PimTapLocalization/Localization.swift build/EmbeddedStrings.swift -swift-version 6 -DPIMTAP_UPDATES -F build/Sparkle -Xlinker -rpath -Xlinker "$PWD/build/Sparkle" \
    Sources/PimTapKit/Platform/AppUpdates.swift Tests/Updates/main.swift -o "$probe/MacOS/PimTap"
"$probe/MacOS/PimTap"

mkdir dist
zip="dist/PimTap-${tag#v}-$arch-update.zip"
ditto -c -k --keepParent "$app" "$zip"
export PIMTAP_UPDATE_PRIVATE_KEY="$(cat test-key)"
wrong=arm64
if [[ $arch == arm64 ]]; then wrong=x86_64; fi
other="dist/PimTap-${tag#v}-$wrong-update.zip"
cp "$zip" "$other"
if ./scripts/update-feed.sh "$tag" "$other"; then exit 1; fi
if ./scripts/update-feed.sh "$tag-beta.1" "$zip"; then exit 1; fi
mkdir -p docs/releases
printf '## 更新说明 · Release notes\n\n- Sample change\n' > "docs/releases/$tag.md"
./scripts/update-feed.sh "$tag" "$zip"
[[ $(xmllint --xpath 'string(/rss/channel/item/description)' "dist/$feed") == *'更新说明 · Release notes'* ]]
if PIMTAP_UPDATE_PRIVATE_KEY="$(openssl rand -base64 32)" ./scripts/update-feed.sh "$tag" "$zip"; then exit 1; fi
verify() { build/Sparkle/bin/sign_update --verify --ed-key-file - "$@" < test-key; }
verify "dist/$feed"
sig=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "dist/$feed")
verify "$zip" "$sig"
printf 'changed' >> "$zip"
if verify "$zip" "$sig"; then exit 1; fi
sed -i '' 's|<title>PimTap</title>|<title>Changed</title>|' "dist/$feed"
if verify "dist/$feed"; then exit 1; fi
unset PIMTAP_UPDATE_PRIVATE_KEY
plutil -insert PimTapPrerelease -string beta.1 Resources/Info.plist
plutil -replace CFBundleVersion -string "$(( $(plutil -extract CFBundleVersion raw Resources/Info.plist) + 1 ))" Resources/Info.plist
./scripts/package.sh --release
plutil -insert PimTapPrerelease -string beta.1 "$probe/Info.plist"
"$probe/MacOS/PimTap"
beta="$tag-beta.1"
betaZip="dist/PimTap-${beta#v}-$arch-update.zip"
ditto -c -k --keepParent "$app" "$betaZip"
export PIMTAP_UPDATE_PRIVATE_KEY="$(cat test-key)"
if ./scripts/update-feed.sh "$tag" "$betaZip"; then exit 1; fi
if ./scripts/update-feed.sh "$tag-beta.2" "$betaZip"; then exit 1; fi
printf '## Beta fixture\n\n- Test release\n' > "docs/releases/$beta.md"
./scripts/update-feed.sh "$beta" "$betaZip"
verify "dist/$feed"
[[ $(xmllint --xpath 'string(/rss/channel/item/*[local-name()="channel"])' "dist/$feed") == beta ]]
[[ $(xmllint --xpath 'string(/rss/channel/item/*[local-name()="shortVersionString"])' "dist/$feed") == "${beta#v}" ]]
[[ $(xmllint --xpath 'string(//enclosure/@url)' "dist/$feed") == "https://github.com/sample/PimTap/releases/download/$beta/${betaZip:t}" ]]
verify "$betaZip" "$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "dist/$feed")"
sed -i '' 's|<sparkle:channel>beta</sparkle:channel>||' "dist/$feed"
if verify "dist/$feed"; then exit 1; fi
echo 'PASS · signed update feed, app archive, channel and integrity checks'
