#!/bin/zsh
set -euo pipefail
umask 077
# Only the publisher needs access to the marketplace signing key.
marketSecret=${PIMTAP_MARKET_PRIVATE_KEY:-}
unset PIMTAP_MARKET_PRIVATE_KEY
cd -P "$(dirname "$0")/.."
# Explicit review list. Never enumerate unreviewed contributions automatically.
plugins=(Chat JSON Currency)
if (( $# > 1 )) || [[ $# == 1 && "$1" != --export-github && ${plugins[(Ie)$1]} == 0 ]]; then
    echo "用法: $0 [$plugins | --export-github]" >&2
    exit 1
fi
mkdir -p build/PluginMarket
stage=$(mktemp -d "$PWD/build/.plugins.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
kit=Sources/PimTapKit
arch=$(uname -m)
flags=(-swift-version 6 -O -target "$arch-apple-macosx14.0" -parse-as-library)
swiftc $flags $kit/Plugins/PluginFormat.swift scripts/plugin-publisher.swift -o "$stage/publisher"
if [[ "${1:-}" == --export-github ]]; then
    # Export only files authenticated by the pinned public key. Never push a checkout.
    "$stage/publisher" --export-github "$stage/$arch"
    output=$(mktemp -d "$PWD/build/GitHubMarket.XXXXXXXX")
    mv "$stage/$arch" "$output/"
    echo "$output"
    exit 0
fi
for name in $plugins; do
    if (( $# == 1 )) && [[ $name != "$1" ]]; then continue; fi
    manifest="Plugins/$name/manifest.json"
    id=$(plutil -extract id raw "$manifest")
    plutil -create xml1 "$stage/$name.plist"
    plutil -insert CFBundleIdentifier -string "$id" "$stage/$name.plist"
    plutil -insert CFBundleName -string "PimTap $name" "$stage/$name.plist"
    plutil -insert CFBundleDevelopmentRegion -string zh-Hans "$stage/$name.plist"
    plutil -insert CFBundleLocalizations -json '["zh-Hans", "en"]' "$stage/$name.plist"
    plutil -insert CFBundleExecutable -string Plugin "$stage/$name.plist"
    entitlements="$stage/$name.entitlements"
    plutil -create xml1 "$entitlements"
    plutil -insert 'com\.apple\.security\.app-sandbox' -bool YES "$entitlements"
    if [[ $(plutil -extract network raw "$manifest") == true ]]; then
        plutil -insert 'com\.apple\.security\.network\.client' -bool YES "$entitlements"
    fi
    sources=(Plugins/SDK/*.swift Plugins/"$name"/*.swift "Plugins/Logic/$name.swift"
        $kit/UI/{Panel,Controls,Dialogs,SettingsControls}.swift $kit/Plugins/PluginHTTP.swift)
    if [[ $name == Chat ]]; then sources+=($kit/Language/ChatImage.swift); fi
    swift scripts/embed-localization.swift $sources > "$stage/EmbeddedStrings.swift"
    swiftc $flags -D PIMTAP_PLUGIN $sources Sources/PimTapLocalization/Localization.swift "$stage/EmbeddedStrings.swift" \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$stage/$name.plist" -o "$stage/$name"
    codesign --force --sign - --identifier "$id" --options runtime --entitlements "$entitlements" "$stage/$name"
    codesign --verify --strict "$stage/$name"
done
if [[ -n "$marketSecret" ]]; then
    PIMTAP_MARKET_PRIVATE_KEY="$marketSecret" "$stage/publisher" "$stage" $plugins
else
    "$stage/publisher" "$stage" $plugins
fi
for file in "$stage"/*.pimtapplugin "$stage/public.key" "$stage/catalog.json"; do
    install -S -m 644 "$file" build/PluginMarket/
done
echo "Market: $PWD/build/PluginMarket"
