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
unset PIMTAP_UPDATE_PRIVATE_KEY
export PIMTAP_UPDATE_PUBLIC_KEY=$(swift -e '
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedData().write(to: URL(fileURLWithPath: "test-key"))
print(key.publicKey.rawRepresentation.base64EncodedString())')
export PIMTAP_UPDATE_REPOSITORY=sample/PimTap
if PIMTAP_UPDATE_REPOSITORY=sample/../other ./scripts/package.sh; then exit 1; fi
./scripts/package.sh
app=build/PimTap.app
plist="$app/Contents/Info.plist"
tag="v$(plutil -extract CFBundleShortVersionString raw "$plist")"
[[ $(plutil -extract SUFeedURL raw "$plist") == https://github.com/sample/PimTap/releases/latest/download/appcast.xml ]]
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
zip=dist/PimTap.zip
ditto -c -k --keepParent "$app" "$zip"
export PIMTAP_UPDATE_PRIVATE_KEY="$(cat test-key)"
if ./scripts/update-feed.sh "$tag-beta.1" "$zip"; then exit 1; fi
./scripts/update-feed.sh "$tag" "$zip"
if PIMTAP_UPDATE_PRIVATE_KEY="$(openssl rand -base64 32)" ./scripts/update-feed.sh "$tag" "$zip"; then exit 1; fi
verify() { build/Sparkle/bin/sign_update --verify --ed-key-file - "$@" < test-key; }
verify dist/appcast.xml
sig=$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' dist/appcast.xml)
verify "$zip" "$sig"
printf 'changed' >> "$zip"
if verify "$zip" "$sig"; then exit 1; fi
sed -i '' 's|<title>PimTap</title>|<title>Changed</title>|' dist/appcast.xml
if verify dist/appcast.xml; then exit 1; fi
echo 'PASS · signed update feed, app archive, channel and integrity checks'
