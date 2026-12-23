#!/bin/bash
# Usage: ./scripts/dmg.sh build/PimTap.app build/PimTap-arm64.dmg
set -euo pipefail
app=$1
image=$2
[[ $app == */PimTap.app || $app == PimTap.app ]] || exit 1
[[ $image == *.dmg && ! -e $image && ! -L $image ]] || exit 1
codesign --verify --deep --strict "$app"
[[ $(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist") == org.pimtap.app ]] || exit 1
[[ -z $(find "$app" -name '*.dSYM' -o -name '*.pimtapplugin') ]] || exit 1

work=$(mktemp -d "${TMPDIR:-/tmp}/PimTap-dmg.XXXXXXXX")
mounted=false
cleanup() {
    if $mounted; then hdiutil detach "$work/mount" -quiet || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/root" "$work/mount"
ditto "$app" "$work/root/PimTap.app"
ln -s /Applications "$work/root/Applications"
hdiutil create -quiet -volname PimTap -fs HFS+ -format UDZO -srcfolder "$work/root" "$work/PimTap.dmg"
hdiutil verify -quiet "$work/PimTap.dmg"
hdiutil attach -quiet -readonly -nobrowse -mountpoint "$work/mount" "$work/PimTap.dmg"
mounted=true
[[ $(readlink "$work/mount/Applications") == /Applications ]] || exit 1
codesign --verify --deep --strict "$work/mount/PimTap.app"
cmp "$app/Contents/MacOS/PimTap" "$work/mount/PimTap.app/Contents/MacOS/PimTap"
hdiutil detach -quiet "$work/mount"
mounted=false
mv "$work/PimTap.dmg" "$image"
