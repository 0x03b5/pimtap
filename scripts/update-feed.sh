#!/bin/zsh
# Sign only a stable release. Read the signing key from the local Keychain or
# from the signing step's secret via stdin, never a command-line argument.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=$1
archive=$2
source scripts/update-config.sh
[[ -n "$repo" && -f "$archive" && "$archive" == *.zip ]] || exit 1
# Both archives are signed on one Mac. Check the actual bundle inside each ZIP.
stage=$(mktemp -d "$PWD/build/.appcast.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
plist="$stage/Info.plist"
unzip -p "$archive" PimTap.app/Contents/Info.plist > "$plist"
unzip -p "$archive" PimTap.app/Contents/MacOS/PimTap > "$stage/PimTap"
arch=$(lipo -archs "$stage/PimTap")
feedName=$(update_feed_name "$arch")
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
feed=$(plutil -extract SUFeedURL raw "$plist")
if [[ ! "$tag" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' || "$tag" != "v$version" ||
      "$feed" != "https://github.com/$repo/releases/latest/download/$feedName" ||
      "$(plutil -extract SUPublicEDKey raw "$plist")" != "$key" ||
      "$(plutil -extract CFBundleIdentifier raw "$plist")" != org.pimtap.app ||
      "$(plutil -extract CFBundleVersion raw "$plist")" != "$(plutil -extract CFBundleVersion raw Resources/Info.plist)" ||
      "${archive:t}" != "PimTap-$version-$arch-update.zip" ]]; then
    echo '请核对版本标签、更新来源和应用 ZIP。' >&2
    exit 1
fi
if [[ -n "${GITHUB_ACTIONS:-}" && -z "${PIMTAP_UPDATE_PRIVATE_KEY:-}" ]]; then
    echo '未配置更新签名密钥。' >&2
    exit 1
fi

sign() {
    local tool=$1
    shift
    if [[ -n "${PIMTAP_UPDATE_PRIVATE_KEY:-}" ]]; then
        printf '%s' "$PIMTAP_UPDATE_PRIVATE_KEY" | "build/Sparkle/bin/$tool" --ed-key-file - "$@"
    else
        "build/Sparkle/bin/$tool" --account org.pimtap.app "$@"
    fi
}

file=${archive:t}
cp "$archive" "$stage/$file"
notes="docs/releases/$tag.md"
if [[ -s "$notes" ]]; then cp "$notes" "$stage/${file:r}.md"; fi
url="https://github.com/$repo/releases/download/$tag/"
xml="$stage/$feedName"
sign generate_appcast -o "$xml" --embed-release-notes --maximum-deltas 0 --download-url-prefix "$url" --link "https://github.com/$repo/releases/tag/$tag" "$stage"
sign sign_update --verify "$xml"
field() { xmllint --xpath "string($1)" "$xml"; }
[[ "$(field '/rss/channel/*[local-name()="bundleIdentifier"]')" == org.pimtap.app ]]
[[ "$(field '/rss/channel/item/*[local-name()="version"]')" == "$(plutil -extract CFBundleVersion raw "$plist")" ]]
[[ "$(field '/rss/channel/item/enclosure/@url')" == "$url$file" ]]
if [[ -s "$notes" ]]; then [[ -n "$(field '/rss/channel/item/description')" ]]; fi
signature=$(field '/rss/channel/item/enclosure/@*[local-name()="edSignature"]')
[[ -n "$signature" ]]
sign sign_update --verify "$archive" "$signature"
mv "$xml" "${archive:h}/$feedName"
