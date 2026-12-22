#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
destination="$PWD/build/PimTap.app"
preview="$PWD/build/PimTap.png"
if [[ -L "$preview" || ( -e "$preview" && ! -f "$preview" ) ]]; then
    echo "图标导出路径已被占用，请检查 build/PimTap.png。" >&2
    exit 1
fi
if [[ -e "$destination" || -L "$destination" ]]; then
    existing=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null || true)
    if [[ "$existing" != org.pimtap.app || -L "$destination" ]]; then
        echo "目标已有其他应用，请保留原件并检查 build 目录。" >&2
        exit 1
    fi
fi
/usr/bin/swift build -c release --product PimTap
bin=$(/usr/bin/swift build -c release --show-bin-path)
# Sign a complete sibling bundle first. Never overwrite a running executable in place.
/bin/mkdir -p "$PWD/build"
stage=$(/usr/bin/mktemp -d "$PWD/build/.package.XXXXXXXX")
app="$stage/PimTap.app"
contents="$app/Contents"
icons="$stage/PimTap.iconset"
/bin/mkdir -p "$contents/MacOS" "$contents/Resources" "$icons"
/usr/bin/swift scripts/icon.swift "$icons"
/usr/bin/iconutil -c icns "$icons" -o "$contents/Resources/PimTap.icns"
/usr/bin/install -m 644 Resources/PimTapMark.svg "$contents/Resources/PimTapMark.svg"
/usr/bin/install -m 644 LICENSE "$contents/Resources/LICENSE"
/usr/bin/install -m 644 Resources/Info.plist "$contents/Info.plist"
/usr/bin/install -m 755 "$bin/PimTap" "$contents/MacOS/PimTap"
/usr/bin/plutil -lint "$contents/Info.plist"
/usr/bin/codesign --force --sign - --timestamp=none "$app"
/usr/bin/codesign --verify --strict --deep "$app"
/usr/bin/install -S -m 644 "$icons/icon_512x512@2x.png" "$preview"
/usr/bin/swift scripts/publish.swift "$stage" "$destination"
/usr/bin/codesign --verify --strict --deep "$destination"
echo "$destination"
