#!/bin/zsh
# Test a copy of a packaged app. Never provision a certificate or change a trust setting.
set -euo pipefail
cd -P "$(dirname "$0")/../.."
identifier=org.pimtap.app.dev
destination="$PWD/build/PimTap Dev.app"
[[ $(plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist") == "$identifier" ]]
source scripts/package-signing.sh
work=$(mktemp -d "${TMPDIR:-/tmp}/PimTap signing.XXXXXXXX")
trap 'rm -rf "$work"' EXIT

# A broken pin must stop packaging, even if a keychain is unavailable.
home="$work/isolated"
mkdir -p "$home/Library/Developer/PimTap/DevSigning"
print invalid > "$home/Library/Developer/PimTap/DevSigning/identity.sha1"
if HOME="$home" /bin/zsh -euc 'identifier=org.pimtap.app.dev; destination=$1; source scripts/package-signing.sh' test "$destination" 2> "$work/error"; then
    exit 1
fi
grep -q '固定开发签名不可用' "$work/error"
# Release staging must ignore the local developer identity.
/bin/zsh -euc 'identifier=org.pimtap.app; source scripts/package-signing.sh; [[ -z "$local_leaf" ]]'
if [[ -z "$local_leaf" ]]; then
    echo 'SKIP · no fixed development identity on this Mac'
    exit 0
fi
/usr/bin/codesign --verify --deep --strict "$destination"
if HOME="$work" /bin/zsh -euc 'identifier=org.pimtap.app.dev; destination=$1; source scripts/package-signing.sh' test "$destination" 2> "$work/missing"; then
    exit 1
fi
grep -q '现有开发版签名与本机配置不符' "$work/missing"

# Change the signed content of each component. New hashes must still satisfy
# the designated requirements extracted from the previously published build.
app="$work/PimTap Dev.app"
ditto "$destination" "$app"
plugin='Contents/PlugIns/PimTapFinder.appex'
check_changed_component() {
    local relative=$1 id=$2 requirement original="$destination/$1" candidate="$app/$1"
    requirement=$(codesign -d -r- "$original" 2>&1 | sed -n 's/^designated => //p')
    [[ "$requirement" == "identifier \"$id\" and certificate leaf = H\"$local_leaf\"" ]]
    print fixture > "$candidate/Contents/Resources/signing-test.txt"
    sign_local_component "$candidate" "$id" --preserve-metadata=entitlements,flags
    codesign --verify --strict -R="$requirement" "$candidate"
    local before=$(codesign -dvvv "$original" 2>&1 | sed -n 's/^CDHash=//p')
    local after=$(codesign -dvvv "$candidate" 2>&1 | sed -n 's/^CDHash=//p')
    [[ -n "$before" && -n "$after" && "$before" != "$after" ]]
    echo "PASS · $id retained its identity across a content change"
}
check_changed_component "$plugin/Contents/XPCServices/PimTapFinderActions.xpc" "$identifier.finder.actions"
check_changed_component "$plugin" "$identifier.finder"
check_changed_component . "$identifier"
codesign --verify --strict --deep "$app"
