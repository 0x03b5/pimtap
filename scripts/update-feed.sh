#!/bin/zsh
# Sign only a stable release. Read the signing key from the local Keychain or
# from the signing step's secret via stdin, never a command-line argument.
set -euo pipefail
cd "$(dirname "$0")/.."
tag=$1
archive=$2
plist=build/PimTap.app/Contents/Info.plist
version=$(plutil -extract CFBundleShortVersionString raw "$plist")
feed=$(plutil -extract SUFeedURL raw "$plist")
repo=${PIMTAP_UPDATE_REPOSITORY:?Specify the release repository}
if [[ ! "$tag" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' || "$tag" != "v$version" ||
      "$feed" != "https://github.com/$repo/releases/latest/download/appcast.xml" ||
      ! -f "$archive" || "$archive" != *.zip ]]; then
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

# Do not let generate_appcast process the source ZIP or any previous artifacts.
stage=$(mktemp -d "$PWD/build/.appcast.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
file=${archive:t}
cp "$archive" "$stage/$file"
url="https://github.com/$repo/releases/download/$tag/"
sign generate_appcast --maximum-deltas 0 --download-url-prefix "$url" --link "https://github.com/$repo/releases/tag/$tag" "$stage"
xml="$stage/appcast.xml"
sign sign_update --verify "$xml"
field() { xmllint --xpath "string($1)" "$xml"; }
[[ "$(field '/rss/channel/*[local-name()="bundleIdentifier"]')" == org.pimtap.app ]]
[[ "$(field '/rss/channel/item/*[local-name()="version"]')" == "$(plutil -extract CFBundleVersion raw "$plist")" ]]
[[ "$(field '/rss/channel/item/enclosure/@url')" == "$url$file" ]]
signature=$(field '/rss/channel/item/enclosure/@*[local-name()="edSignature"]')
[[ -n "$signature" ]]
sign sign_update --verify "$archive" "$signature"
mv "$xml" "${archive:h}/appcast.xml"
