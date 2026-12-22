#!/bin/zsh
# Exercise the archive against an actual package, with a disposable recipient key.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
app=build/PimTap.app
sourceBundle=$1
work=$(mktemp -d "${TMPDIR:-/tmp}/PimTap symbols.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
export PIMTAP_DSYM_DIR="$work/archives"
first=$(./scripts/archive-symbols.sh "$app" "$sourceBundle")
dwarf=Contents/Resources/DWARF/PimTap
cmp "$sourceBundle/$dwarf" "$first/$dwarf"
node=$(stat -f %i "$first/$dwarf")
again=$(./scripts/archive-symbols.sh "$app" "$sourceBundle")
[[ "$first" == "$again" && "$node" == "$(stat -f %i "$again/$dwarf")" ]]

# Retrying an interrupted run repairs an empty directory, never a corrupt bundle.
mkdir -p "$work/retry/${first:h:t}"
retry=$(PIMTAP_DSYM_DIR="$work/retry" ./scripts/archive-symbols.sh "$app" "$sourceBundle")
[[ -s "$retry/$dwarf" ]]
print -r -- damaged > "$retry/$dwarf"
if PIMTAP_DSYM_DIR="$work/retry" ./scripts/archive-symbols.sh "$app" "$sourceBundle" 2>/dev/null; then exit 1; fi
[[ "$(cat "$retry/$dwarf")" == damaged ]]
for unsafe in "$work/build/dist" "$work/Example.app/Contents/Symbols"; do
    if PIMTAP_DSYM_DIR="$unsafe" ./scripts/archive-symbols.sh "$app" "$sourceBundle" 2>/dev/null; then exit 1; fi
    [[ ! -e "$unsafe" ]]
done

# A new build number gets its own archive, even when only the metadata changed.
other="$work/Other.app"
mkdir -p "$other/Contents/MacOS"
cp "$app/Contents/Info.plist" "$other/Contents/Info.plist"
cp "$app/Contents/MacOS/PimTap" "$other/Contents/MacOS/PimTap"
build=$(plutil -extract CFBundleVersion raw "$other/Contents/Info.plist")
plutil -replace CFBundleVersion -string "$((build + 1))" "$other/Contents/Info.plist"
second=$(./scripts/archive-symbols.sh "$other" "$sourceBundle")
[[ "$first" != "$second" && -s "$first/$dwarf" && -s "$second/$dwarf" ]]
# Rebuilding the same version with different code must retain both UUIDs.
cp "$app/Contents/Info.plist" "$other/Contents/Info.plist"
exe="$other/Contents/MacOS/PimTap"
echo 'int main(void) { return 0; }' > "$work/sample.c"
/usr/bin/clang -g "$work/sample.c" -o "$exe"
third=$(./scripts/archive-symbols.sh "$other" "$exe.dSYM")
[[ "$third" != "$first" && -s "$first/$dwarf" && -s "$third/$dwarf" ]]
# Round-trip a known image-relative address through the developer tool.
uuid=$(dwarfdump --uuid "$exe" | awk '{print $2}')
base=$(nm "$exe" | awk '$3 == "__mh_execute_header" {print $1}')
entry=$(nm "$exe" | awk '$3 == "_main" {print $1}')
offset=$(printf '%x' "$((16#$entry - 16#$base))")
cat > "$work/report.txt" <<EOF
2026-01-01T00:00:00.123Z CRASH PimTap arch=$(uname -m) imageUUID=$uuid
Crashed thread
#0 PimTap +0x$offset
#0 PimTap +0x$offset
#64 PimTap +0x$offset
EOF
result=$(./scripts/symbolicate.sh "$work/report.txt" "$third")
[[ "$result" == *'main '*'sample.c:1'* && "$result" != *$'\n'* ]]
if ./scripts/symbolicate.sh "$work/report.txt" "$first" 2>/dev/null; then exit 1; fi
cp /usr/bin/true "$other/Contents/MacOS/PimTap"
if ./scripts/archive-symbols.sh "$other" "$sourceBundle" 2>/dev/null; then exit 1; fi

# Only an encrypted copy can leave the runner. The original must be recoverable.
openssl ecparam -name prime256v1 -genkey -noout -out "$work/key.pem"
openssl ec -in "$work/key.pem" -pubout -out "$work/public.pem"
aa archive -D "${first:h}" -recipient-pub "$work/public.pem" -o "$work/test.aea"
if aa list -i "$work/test.aea" >/dev/null 2>&1; then exit 1; fi
aa extract -i "$work/test.aea" -recipient-priv "$work/key.pem" -d "$work/restored"
diff -rq "$first" "$work/restored/${first:h:t}/PimTap.dSYM"
echo 'PASS · dSYM identity, retention, mismatch rejection and encrypted recovery'
