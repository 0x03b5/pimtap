#!/bin/zsh
# Sign the release for its packaged channel. Read the key from the Keychain or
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
suffix=$(plutil -extract PimTapPrerelease raw "$plist" 2>/dev/null) || suffix=''
expected=$(plutil -extract PimTapPrerelease raw Resources/Info.plist 2>/dev/null) || expected=''
./scripts/release-tag.sh "$tag" "$version" "$suffix"
if [[ "$suffix" != "$expected" || "$version" != "$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)" ||
      "$feed" != "https://github.com/$repo/releases/latest/download/$feedName" ||
      "$(plutil -extract SUPublicEDKey raw "$plist")" != "$key" ||
      "$(plutil -extract CFBundleIdentifier raw "$plist")" != org.pimtap.app ||
      "$(plutil -extract CFBundleVersion raw "$plist")" != "$(plutil -extract CFBundleVersion raw Resources/Info.plist)" ||
      "${archive:t}" != "PimTap-${tag#v}-$arch-update.zip" ]]; then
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
channel=()
if [[ -n "$suffix" ]]; then channel=(--channel beta); fi
sign generate_appcast -o "$xml" "${channel[@]}" --embed-release-notes --maximum-deltas 0 --download-url-prefix "$url" --link "https://github.com/$repo/releases/tag/$tag" "$stage"
if [[ -n "$suffix" ]]; then
    # CFBundleShortVersionString stays numeric for macOS. Label Sparkle's
    # offer explicitly, then sign the final XML before it leaves staging.
    python3 - "$xml" "$version" "${tag#v}" <<'PYTHON'
from pathlib import Path
import sys
path, version, label = sys.argv[1:]
p = Path(path)
body = p.read_text()
for field in ("title", "sparkle:shortVersionString"):
    before = f"<{field}>{version}</{field}>"
    if body.count(before) != 1:
        raise SystemExit(f"Unexpected Sparkle field {field}")
    body = body.replace(before, f"<{field}>{label}</{field}>")
p.write_text(body)
PYTHON
    sign sign_update "$xml"
fi
sign sign_update --verify "$xml"
field() { xmllint --xpath "string($1)" "$xml"; }
[[ "$(field '/rss/channel/*[local-name()="bundleIdentifier"]')" == org.pimtap.app ]]
[[ "$(field '/rss/channel/item/*[local-name()="version"]')" == "$(plutil -extract CFBundleVersion raw "$plist")" ]]
[[ "$(field '/rss/channel/item/*[local-name()="shortVersionString"]')" == "${tag#v}" ]]
[[ "$(field '/rss/channel/item/*[local-name()="channel"]')" == "${suffix:+beta}" ]]
[[ "$(field '/rss/channel/item/enclosure/@url')" == "$url$file" ]]
if [[ -s "$notes" ]]; then [[ -n "$(field '/rss/channel/item/description')" ]]; fi
signature=$(field '/rss/channel/item/enclosure/@*[local-name()="edSignature"]')
[[ -n "$signature" ]]
sign sign_update --verify "$archive" "$signature"
mv "$xml" "${archive:h}/$feedName"
