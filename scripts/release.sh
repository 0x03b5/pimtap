#!/bin/bash
# Run only in the tag push job, after both native builds have passed.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $GITHUB_EVENT_NAME == push && $GITHUB_REF_TYPE == tag ]] || exit 1
tag=$GITHUB_REF_NAME
repo=$GITHUB_REPOSITORY
version=$(python3 -c 'import plistlib; print(plistlib.load(open("Resources/Info.plist", "rb"))["CFBundleShortVersionString"])')
./scripts/release-tag.sh "$tag" "$version"
base="PimTap-${tag#v}"
cd build/dist
files=("$base-arm64.dmg" "$base-x86_64.dmg" "$base-source.zip")
channel=(--latest)
if [[ $tag == *-* ]]; then
    channel=(--prerelease --latest=false)
elif [[ "$repo" == 0x03b5/pimtap || -n "${PIMTAP_UPDATE_PUBLIC_KEY:-}" ]]; then
    files+=("$base-arm64-update.zip" appcast.xml "$base-x86_64-update.zip" appcast-x86_64.xml)
fi

# Recompute the manifest from the allowlist. Never publish a wildcard or dSYMs.
export LC_ALL=C
for file in "${files[@]}"; do
    [[ -s $file && -f $file && ! -L $file ]] || { echo "Invalid asset: $file" >&2; exit 1; }
done
shasum -a 256 "${files[@]}" | sort | diff -u <(sort SHA256SUMS) -
commit=$(gh api "repos/$repo/commits/refs/tags/$tag" --jq .sha)
[[ $commit == "$GITHUB_SHA" ]] || { echo 'Tag moved during the build.' >&2; exit 1; }

url="https://github.com/$repo/releases/download/$tag"
notes=""
if [[ -f "../../docs/releases/$tag.md" ]]; then notes=$(cat "../../docs/releases/$tag.md"); fi
gh release create "$tag" --repo "$repo" --verify-tag "${channel[@]}" \
    --title "PimTap ${tag#v}" --notes-file - "${files[@]}" SHA256SUMS <<NOTES
$notes

## 下载与安装 · Download and install

[Apple Silicon (M 系列) · DMG]($url/$base-arm64.dmg) · [Intel · DMG]($url/$base-x86_64.dmg)

下载适合你 Mac 的 DMG，双击打开，将 **PimTap.app** 拖到 **Applications（应用程序）**，再从「应用程序」启动。应用使用临时签名，未经 Apple 公证。若系统阻止打开，请核对来源和 [SHA-256]($url/SHA256SUMS)，确认信任后可在「系统设置 → 隐私与安全性」选择「仍要打开」。

Open the DMG for your Mac, drag **PimTap.app** to **Applications**, then launch it from there. The app is ad hoc signed and has not been notarized by Apple. If macOS blocks it, verify the source and [SHA-256]($url/SHA256SUMS). If you trust the download, choose **Open Anyway** in System Settings → Privacy & Security.

macOS 14+ · CI: macOS 15/26 (Intel), macOS 27 (Apple Silicon) · [对应源码 / Source]($url/$base-source.zip) · GPL-3.0-only
NOTES
