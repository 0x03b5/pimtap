#!/bin/bash
# The official release is signed on the release Mac, after both CI builds.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 2 && ( $1 == prepare || $1 == verify ) ]] || exit 2
mode=$1
tag=$2
value() { /usr/bin/plutil -extract "$1" raw "$2"; }
version=$(value CFBundleShortVersionString Resources/Info.plist)
suffix=$(value PimTapPrerelease Resources/Info.plist 2>/dev/null || true)
./scripts/release-tag.sh "$tag" "$version" "$suffix"
base="PimTap-${tag#v}"
leaf=b67a30f202176f0fae5ea2f9132284964459ac23
keychain="${PIMTAP_RELEASE_KEYCHAIN:-$HOME/Library/Keychains/PimTap-Release.keychain-db}"
work=$(mktemp -d "$PWD/build/.sign.XXXXXXXX")
mounted=false
cleanup() {
    if $mounted; then hdiutil detach -quiet "$work/mount" || return 1; fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/mount" "$work/dist"
if [[ $mode == prepare ]]; then
    [[ ! -e build/dist && ! -L build/dist && -f "$keychain" ]]
    input=build/unsigned
    (cd "$input" && shasum -a 256 PimTap-* | sort | diff -u <(sort SHA256SUMS) -)
    cp "$input/$base-source.zip" "$work/dist/"
else
    input=build/dist
fi

component() {
    local bundle=$1 id=$2 info rule
    info="$bundle/Contents/Info.plist"
    [[ ! -L "$bundle" && $(value CFBundleIdentifier "$info") == "$id" ]]
    [[ $(value CFBundleVersion "$info") == "$(value CFBundleVersion Resources/Info.plist)" ]]
    [[ $(value CFBundleShortVersionString "$info") == "$version" ]]
    [[ $(lipo -archs "$bundle/Contents/MacOS/$(value CFBundleExecutable "$info")") == "$arch" ]]
    rule="identifier \"$id\" and certificate leaf = H\"$leaf\""
    if [[ $mode == prepare ]]; then
        codesign --force --timestamp=none --keychain "$keychain" --sign "$leaf" \
            --preserve-metadata=entitlements,flags -r="designated => $rule" "$bundle"
    fi
    codesign --verify --strict -R="$rule" "$bundle"
    [[ $(codesign -d -r- "$bundle" 2>&1 | sed -n 's/^designated => //p') == "$rule" ]]
}

for arch in arm64 x86_64; do
    file="$base-$arch"
    dir="$work/$arch"
    ditto -x -k "$input/$file-update.zip" "$dir"
    app="$dir/PimTap.app"
    codesign --verify --deep --strict "$app"
    [[ $(value PimTapPrerelease "$app/Contents/Info.plist" 2>/dev/null || true) == "$suffix" ]]
    [[ ! -e "$app/Contents/Library/HelperTools" ]]
    finder="$app/Contents/PlugIns/PimTapFinder.appex"
    codesign -d --entitlements - --xml "$finder" > "$dir/entitlements.plist"
    plutil -lint "$dir/entitlements.plist"
    component "$finder/Contents/XPCServices/PimTapFinderActions.xpc" org.pimtap.app.finder.actions
    component "$finder" org.pimtap.app.finder
    component "$app" org.pimtap.app
    codesign -d --entitlements - --xml "$finder" | cmp - "$dir/entitlements.plist"
    codesign --verify --deep --strict "$app"
    if [[ $mode == prepare ]]; then
        ditto -c -k --keepParent "$app" "$work/dist/$file-update.zip"
        ./scripts/dmg.sh "$app" "$work/dist/$file.dmg"
    else
        hdiutil verify -quiet "$input/$file.dmg"
        hdiutil attach -readonly -quiet -nobrowse -mountpoint "$work/mount" "$input/$file.dmg"
        mounted=true
        [[ $(readlink "$work/mount/Applications") == /Applications ]]
        codesign --verify --deep --strict "$work/mount/PimTap.app"
        diff -qr --no-dereference "$app" "$work/mount/PimTap.app"
        hdiutil detach -quiet "$work/mount"
        mounted=false
    fi
done
if [[ $mode == prepare ]]; then mv "$work/dist" build/dist; fi
