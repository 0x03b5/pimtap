#!/bin/zsh
# Archive only the symbols that match the signed executable about to be published.
set -euo pipefail
umask 077
app=$1
sourceBundle=$2
root=${PIMTAP_DSYM_DIR:-$HOME/Library/Developer/PimTap/Symbols}
plist="$app/Contents/Info.plist"
version=$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$plist")
build=$(/usr/bin/plutil -extract CFBundleVersion raw "$plist")
if [[ ! "$version" =~ '^[0-9]+[.][0-9]+[.][0-9]+$' || ! "$build" =~ '^[0-9]+$' ]]; then
    echo '无法按版本归档符号文件，请检查版本号和构建号。' >&2
    exit 1
fi

# Compare the full set of architecture/UUID pairs, independent of slice order.
identifiers() {
    /usr/bin/dwarfdump --uuid "$1" | /usr/bin/awk '
        $1 == "UUID:" && length($2) == 36 && $2 ~ /^[A-Fa-f0-9-]+$/ && $3 ~ /^[(][a-zA-Z0-9_]+[)]$/ {
            print substr($3, 2, length($3) - 2) "-" toupper($2)
            count++
        }
        END { if (!count) exit 1 }
    ' | LC_ALL=C /usr/bin/sort
}
ids=$(identifiers "$app/Contents/MacOS/PimTap")
name="PimTap-$version-$build-$(print -r -- "$ids" | /usr/bin/paste -sd '_' -)"
archive="$root/$name"
verify_symbols() {
    local dwarf="$1/Contents/Resources/DWARF/PimTap"
    [[ -f "$1/Contents/Info.plist" && -s "$dwarf" && ! -L "$1" && ! -L "$dwarf" ]] || return 1
    [[ "$(identifiers "$dwarf")" == "$ids" ]] || return 1
    /usr/bin/dwarfdump --show-section-sizes "$dwarf" | /usr/bin/awk '$1 == "__debug_info" && $2 > 0 { seen=1 } END { exit !seen }' || return 1
    /usr/bin/dwarfdump --verify --quiet "$dwarf"
}

case "${root:A:l}/" in
    *.app/*|*/build/dist/*)
        echo '符号归档不能放在应用包或公开发布目录内。' >&2
        exit 1 ;;
esac
[[ ! -L "$root" && ! -L "$archive" && ! -L "$archive/PimTap.dSYM" ]]
/bin/mkdir -p "$root"
if [[ ! -e "$archive/PimTap.dSYM" ]]; then
    stage=$(/usr/bin/mktemp -d "$root/.symbols.XXXXXXXX")
    trap '/bin/rm -rf "$stage"' EXIT
    /bin/cp -R "$sourceBundle" "$stage/PimTap.dSYM"
    if ! verify_symbols "$stage/PimTap.dSYM"; then
        echo 'dSYM 缺失、损坏或与应用架构及 UUID 不匹配，已停止打包。' >&2
        exit 1
    fi
    # Retry safely if a previous packaging run stopped after creating the folder.
    /bin/mkdir -p "$archive"
    /bin/mv -n "$stage/PimTap.dSYM" "$archive/"
fi
if ! verify_symbols "$archive/PimTap.dSYM"; then
    echo '已归档的 dSYM 无法验证，已保留原件并停止打包。' >&2
    exit 1
fi
print -r -- "$archive/PimTap.dSYM"
