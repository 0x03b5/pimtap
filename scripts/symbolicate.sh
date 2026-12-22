#!/bin/zsh
# Only pass validated binary-relative PimTap offsets to atos. Never evaluate report text.
set -euo pipefail
if (( $# != 2 )); then
    echo '用法: scripts/symbolicate.sh 诊断日志.txt PimTap.dSYM或PimTap.app' >&2
    exit 2
fi
report=$1
symbols=$2
case "$symbols" in
    *.dSYM) symbols="$symbols/Contents/Resources/DWARF/PimTap" ;;
    *.app) symbols="$symbols/Contents/MacOS/PimTap" ;;
esac
[[ -f "$report" && -f "$symbols" ]] || { echo '请检查日志、应用或符号文件的位置。' >&2; exit 2; }

# A report may contain crashes from different versions of the app.
matched=0
while read -r label uuid cpu rest; do
    [[ "$label" == UUID: ]] || continue
    arch=$(echo "$cpu" | tr -d '()')
    offsets=()
    frames=()
    while read -r number trace frame offset; do
        frames+=("崩溃 #$number $trace $frame +$offset")
        offsets+=("$offset")
    done < <(/usr/bin/awk -v uuid="$uuid" -v arch="$arch" '
        $2 == "CRASH" {
            number++
            if (number > 3) exit
            selected = ($3 == "PimTap" && $4 == "arch=" arch && $5 == "imageUUID=" uuid)
            trace = ""
        }
        $0 == "Crashed thread" { trace = "thread" }
        $0 == "Last exception backtrace" { trace = "exception" }
        selected && trace && $1 ~ /^#([0-9]|[1-5][0-9]|6[0-3])$/ && $2 == "PimTap" && $3 ~ /^\+0x[0-9a-f]+$/ && length($3) <= 11 {
            if (seen[number, trace, $1]++) next
            print number, trace, $1, substr($3, 2)
        }
    ' < "$report")
    (( ${#offsets[@]} )) || continue
    matched=1
    /usr/bin/atos -o "$symbols" -arch "$arch" -offset "${offsets[@]}" | while IFS= read -r functionName; do
        printf '%s  %s\n' "$frames[1]" "$functionName"
        shift frames
    done
done < <(/usr/bin/dwarfdump --uuid "$symbols")
if (( !matched )); then
    echo '未找到匹配的 PimTap 栈帧。请核对日志中的 imageUUID、架构与发布构建。' >&2
    exit 1
fi
