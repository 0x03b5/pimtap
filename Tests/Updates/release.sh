#!/bin/bash
# Exercise the same release entry point without credentials or a network call.
set -euo pipefail
cd "$(dirname "$0")/../.."
python3 -B Tests/Updates/feeds.py
work=$(mktemp -d "${TMPDIR:-/tmp}/PimTap-release.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{scripts,Resources,build/dist}
cp scripts/release*.sh "$work/scripts/"
cat > "$work/scripts/publish-beta-feed.py" <<'STUB'
import os, sys
assert sys.argv[1:3] == [os.environ['GITHUB_REPOSITORY'], os.environ['GITHUB_REF_NAME']]
with open('../../channels', 'a') as log:
    print(sys.argv[3], file=log)
STUB
cp Resources/Info.plist "$work/Resources/"
cd "$work"
cat > gh <<'STUB'
#!/bin/bash
set -eu
if [[ $1 == api ]]; then echo "${REMOTE_SHA:-$GITHUB_SHA}"; exit; fi
[[ $1 == release && $2 == create && $3 == "$GITHUB_REF_NAME" ]] || exit 1
printf '%s\n' "$@" > ../../args
cat > ../../notes
STUB
chmod +x gh
unset GH_TOKEN GITHUB_TOKEN REMOTE_SHA PIMTAP_UPDATE_PUBLIC_KEY
export PATH="$PWD:$PATH" GITHUB_EVENT_NAME=push GITHUB_REF_TYPE=tag
export GITHUB_REPOSITORY=sample/PimTap GITHUB_SHA=abc123
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
reject() {
    if env "$@" ./scripts/release.sh >/dev/null 2>&1; then echo 'Unexpected publish' >&2; exit 1; fi
}
for bad in v0.1 v1.2.3.4 "v1$version" "v$version-" "v$version-beta..2" "v$version-rc/1" "v$version.1" "v$version-rc+1"; do
    if ./scripts/release-tag.sh "$bad" "$version" 2>/dev/null; then exit 1; fi
done
prepare() {
    export GITHUB_REF_NAME="v$1"
    base="PimTap-$1"
    for suffix in arm64.dmg x86_64.dmg source.zip; do echo fixture > "build/dist/$base-$suffix"; done
    (cd build/dist && shasum -a 256 "$base"-{arm64.dmg,x86_64.dmg,source.zip} > SHA256SUMS)
}
plutil -replace PimTapPrerelease -string beta.1 Resources/Info.plist
prepare "$version-beta.1"
reject PIMTAP_UPDATE_PUBLIC_KEY=fixture
reject GITHUB_REPOSITORY=0x03b5/pimtap
for file in "$base-arm64-update.zip" "$base-x86_64-update.zip" appcast.xml appcast-x86_64.xml; do
    echo fixture > "build/dist/$file"
    (cd build/dist && shasum -a 256 "$file" >> SHA256SUMS)
done
PIMTAP_UPDATE_PUBLIC_KEY=fixture ./scripts/release.sh
grep -Fx -- --prerelease args
grep -Fx -- --latest=false args
grep -F "/$GITHUB_REF_NAME/$base-arm64.dmg" notes
grep -Fx "$base-x86_64.dmg" args
grep -Fx appcast.xml args
grep -Fx "$base-x86_64-update.zip" args
diff -u <(printf '%s\n' --check --publish) channels
if grep -E '^--latest$|dSYM' args; then exit 1; fi
plutil -remove PimTapPrerelease Resources/Info.plist
reject PIMTAP_UPDATE_PUBLIC_KEY=fixture
prepare "$version"
mkdir -p docs/releases
echo 'PimTap release notes fixture' > "docs/releases/$GITHUB_REF_NAME.md"
reject GITHUB_EVENT_NAME=workflow_dispatch
reject GITHUB_REF_TYPE=branch
reject REMOTE_SHA=moved
reject PIMTAP_UPDATE_PUBLIC_KEY=fixture
reject GITHUB_REPOSITORY=0x03b5/pimtap
./scripts/release.sh
grep -Fx -- --latest args
grep -Fx -- --verify-tag args
grep -Fx 'PimTap release notes fixture' notes
export PIMTAP_UPDATE_PUBLIC_KEY=fixture
echo fixture > "build/dist/$base-arm64-update.zip"
echo fixture > build/dist/appcast.xml
(cd build/dist && shasum -a 256 "$base-arm64-update.zip" appcast.xml >> SHA256SUMS)
reject
echo fixture > "build/dist/$base-x86_64-update.zip"
echo fixture > build/dist/appcast-x86_64.xml
(cd build/dist && shasum -a 256 "$base-x86_64-update.zip" appcast-x86_64.xml >> SHA256SUMS)
./scripts/release.sh
# Even complete artifacts cannot auto-publish the official app with ad hoc signatures.
reject GITHUB_REPOSITORY=0x03b5/pimtap PIMTAP_UPDATE_PUBLIC_KEY=''
diff -u <(printf '%s\n' --check --publish --check --publish) channels
grep -Fx appcast.xml args
grep -Fx "$base-arm64-update.zip" args
grep -Fx appcast-x86_64.xml args
grep -Fx "$base-x86_64-update.zip" args
echo damage >> "build/dist/$base-arm64.dmg"
reject
echo 'PASS · release channels, tag identity, required assets and checksums'
