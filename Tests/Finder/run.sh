#!/bin/zsh
# Sandbox an isolated test driver. No Finder registration, no change to the
# extension switch, no general clipboard or existing documents.
set -euo pipefail
cd -P "$(dirname "$0")/../.."
smoke=${1:-$(swift build --show-bin-path)/NativeSmoke}
plugin="$PWD/build/PimTap Dev.app/Contents/PlugIns/PimTapFinder.appex"
[[ -x "$smoke" && $(plutil -extract CFBundleIdentifier raw "$plugin/Contents/Info.plist") == org.pimtap.app.dev.finder ]]
codesign --verify --strict --deep "$plugin"
"$smoke" --finder-checks --finder-package "$PWD/build/PimTap Dev.app" --finder-delivery
work=$(mktemp -d "$PWD/build/PimTapFinderCheck-XXXXXXXX")
domain="org.pimtap.finder-test.$(uuidgen)"
trap '/usr/bin/defaults delete "$domain" >/dev/null 2>&1 || true; /bin/rm -rf -- "$work"' EXIT
contents="$work/Test.appex/Contents"
mkdir -p "$contents/MacOS" "$work/Sample"
cp "$plugin/Contents/Info.plist" "$contents/Info.plist"
plutil -remove NSExtension "$contents/Info.plist"
plutil -replace CFBundleExecutable -string NativeSmoke "$contents/Info.plist"
cp "$smoke" "$contents/MacOS/NativeSmoke"
cp -R "$plugin/Contents/Resources" "$plugin/Contents/XPCServices" "$contents/"
codesign -d --entitlements :- "$plugin" > "$work/test.entitlements" 2>/dev/null
codesign --force --sign - --timestamp=none --options runtime --entitlements "$work/test.entitlements" "$work/Test.appex"
"$contents/MacOS/NativeSmoke" --finder-service
for suffix in docx xlsx pptx; do
    artifacts=("$work/Sample"/*.$suffix(N))
    (( $#artifacts == 1 ))
    cmp "$artifacts[1]" "$plugin/Contents/Resources/Templates/Blank.$suffix"
done
for suffix in txt md sh; do
    artifacts=("$work/Sample"/*.$suffix(N))
    (( $#artifacts == 1 ))
    [[ ! -x "$artifacts[1]" ]]
done
python3 Tests/Finder/templates.py "$plugin/Contents/Resources/Templates"

# Use a separate suite for both processes. The user's app and extension
# preferences are never changed. Re-sign only copies inside the test fixture.
worker="$contents/XPCServices/PimTapFinderActions.xpc"
mkdir "$work/Sample/en" "$work/Sample/zh-Hans"
for plist in "$contents/Info.plist" "$worker/Contents/Info.plist"; do
    plutil -replace PimTapFinderLanguageDomain -string "$domain" "$plist"
done
plutil -replace 'com\.apple\.security\.temporary-exception\.shared-preference\.read-only' -json "[\"$domain\"]" "$work/test.entitlements"
codesign --force --sign - --timestamp=none --options runtime "$worker"
codesign --force --sign - --timestamp=none --options runtime --entitlements "$work/test.entitlements" "$work/Test.appex"
/usr/bin/defaults write "$domain" language -string en
"$contents/MacOS/NativeSmoke" --finder-service --expect-language en
/usr/bin/defaults write "$domain" language -string fr
"$contents/MacOS/NativeSmoke" --finder-service --expect-language zh-Hans
