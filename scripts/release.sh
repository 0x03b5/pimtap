#!/bin/bash
# Publish the tagged CI artifacts, including locally signed feeds when the
# signing key is kept in the release Mac's Keychain.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# == 2 && $1 == --local ]]; then
    tag=$2
    repo=0x03b5/pimtap
    [[ "$(git remote get-url --push github)" == "git@github.com:$repo.git" ]]
    revision=$(git rev-parse --verify "refs/tags/$tag^{commit}")
    [[ "$revision" == "$(git rev-parse --verify refs/heads/github-main)" ]]
elif [[ $# == 0 && $GITHUB_EVENT_NAME == push && $GITHUB_REF_TYPE == tag ]]; then
    tag=$GITHUB_REF_NAME
    repo=$GITHUB_REPOSITORY
    revision=$GITHUB_SHA
else
    exit 1
fi
version=$(python3 -c 'import plistlib; print(plistlib.load(open("Resources/Info.plist", "rb"))["CFBundleShortVersionString"])')
suffix=$(python3 -c 'import plistlib; print(plistlib.load(open("Resources/Info.plist", "rb")).get("PimTapPrerelease", ""))')
./scripts/release-tag.sh "$tag" "$version" "$suffix"
signature_zh='临时签名'
signature_en='ad hoc signed'
if [[ $repo == 0x03b5/pimtap ]]; then
    [[ $# == 2 ]] || { echo 'Official releases require local code signing.' >&2; exit 1; }
    ./scripts/release-sign.sh verify "$tag"
    signature_zh='固定自签名证书'
    signature_en='signed with a fixed self-signed certificate'
fi
base="PimTap-${tag#v}"
cd build/dist
files=("$base-arm64.dmg" "$base-x86_64.dmg" "$base-source.zip")
channel=(--latest)
signed=false
if [[ $tag == *-* ]]; then
    channel=(--prerelease --latest=false)
fi
if [[ "$repo" == 0x03b5/pimtap || -n "${PIMTAP_UPDATE_PUBLIC_KEY:-}" ]]; then
    signed=true
    files+=("$base-arm64-update.zip" appcast.xml "$base-x86_64-update.zip" appcast-x86_64.xml)
fi

# Recompute the manifest from the allowlist. Never publish a wildcard or dSYMs.
export LC_ALL=C
for file in "${files[@]}"; do
    [[ -s $file && -f $file && ! -L $file ]] || { echo "Invalid asset: $file" >&2; exit 1; }
done
shasum -a 256 "${files[@]}" | sort | diff -u <(sort SHA256SUMS) -
if [[ $# == 2 ]]; then
    [[ "$(unzip -z "$base-source.zip" | tail -n 1)" == "$revision" ]] || { echo 'Source archive does not match the tag.' >&2; exit 1; }
    for arch in arm64 x86_64; do
        feed=appcast.xml
        if [[ $arch == x86_64 ]]; then feed=appcast-x86_64.xml; fi
        ../Sparkle/bin/sign_update --account org.pimtap.app --verify "$feed"
        signature=$(xmllint --xpath 'string(/rss/channel/item/enclosure/@*[local-name()="edSignature"])' "$feed")
        [[ -n "$signature" ]]
        ../Sparkle/bin/sign_update --account org.pimtap.app --verify "$base-$arch-update.zip" "$signature"
    done
fi
commit=$(gh api "repos/$repo/commits/refs/tags/$tag" --jq .sha)
[[ $commit == "$revision" ]] || { echo 'Tag moved during the build.' >&2; exit 1; }
if $signed; then python3 ../../scripts/publish-beta-feed.py "$repo" "$tag" --check; fi

url="https://github.com/$repo/releases/download/$tag"
notes=""
if [[ -f "../../docs/releases/$tag.md" ]]; then notes=$(cat "../../docs/releases/$tag.md"); fi
gh release create "$tag" --repo "$repo" --verify-tag "${channel[@]}" \
    --title "PimTap ${tag#v}" --notes-file - "${files[@]}" SHA256SUMS <<NOTES
$notes

## 下载与安装 · Download and install

[Apple Silicon (M 系列) · DMG]($url/$base-arm64.dmg) · [Intel · DMG]($url/$base-x86_64.dmg)

下载适合你 Mac 的 DMG，双击打开，将 **PimTap.app** 拖到 **Applications（应用程序）**，再从「应用程序」启动。应用使用${signature_zh}，未经 Apple 公证。若系统阻止打开，请核对来源和 [SHA-256]($url/SHA256SUMS)，确认信任后可在「系统设置 → 隐私与安全性」选择「仍要打开」。

Open the DMG for your Mac, drag **PimTap.app** to **Applications**, then launch it from there. The app is $signature_en and has not been notarized by Apple. If macOS blocks it, verify the source and [SHA-256]($url/SHA256SUMS). If you trust the download, choose **Open Anyway** in System Settings → Privacy & Security.

macOS 14+ · CI: macOS 15/26 (Intel), macOS 27 (Apple Silicon) · [对应源码 / Source]($url/$base-source.zip) · GPL-3.0-only
NOTES
if $signed; then python3 ../../scripts/publish-beta-feed.py "$repo" "$tag" --publish; fi
