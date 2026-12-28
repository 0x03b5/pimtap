#!/bin/zsh
set -euo pipefail
cd -P "$(dirname "$0")/.."
name=PimTap
identifier=org.pimtap.app
if (( $# == 0 )); then
    name="PimTap Dev"
    identifier=org.pimtap.app.dev
    if [[ -n ${PIMTAP_LID_HOST:-} ]]; then
        echo '合盖服务需要正式版身份，请使用 ./scripts/package.sh --release。' >&2
        exit 1
    fi
    export PIMTAP_UPDATE_REPOSITORY=off PIMTAP_UPDATE_PUBLIC_KEY=''
elif (( $# != 1 )) || [[ "$1" != --release ]]; then
    echo '用法：./scripts/package.sh [--release]' >&2
    exit 1
fi
destination="$PWD/build/$name.app"
preview="$PWD/build/PimTap.png"
if [[ -L "$preview" || ( -e "$preview" && ! -f "$preview" ) ]]; then
    echo "图标导出路径已被占用，请检查 build/PimTap.png。" >&2
    exit 1
fi
if [[ -e "$destination" || -L "$destination" ]]; then
    existing=$(/usr/bin/plutil -extract CFBundleIdentifier raw "$destination/Contents/Info.plist" 2>/dev/null || true)
    if [[ "$existing" != "$identifier" || -L "$destination" ]]; then
        echo "目标已有其他应用，请保留原件并检查 build 目录。" >&2
        exit 1
    fi
fi
source scripts/package-signing.sh
source scripts/update-config.sh
marketKey=${PIMTAP_MARKET_PUBLIC_KEY:-}
marketURL=${PIMTAP_MARKET_URL:-github}
marketSnapshot=""
if [[ "$marketURL" == github ]]; then
    market=Sources/PimTapKit/Plugins/Market
    githubKey=$(plutil -extract publicKey raw "$market/GitHub.plist")
    [[ -z "$marketKey" || "$marketKey" == "$githubKey" ]] || { echo 'GitHub 市场公钥不匹配。' >&2; exit 1; }
    marketKey=$githubKey
    marketURL="$(plutil -extract baseURL raw "$market/GitHub.plist")/$(uname -m)"
    marketSnapshot="$market/$(uname -m).json"
elif [[ "$marketURL" == local ]]; then
    market="$PWD/build/PluginMarket"
    [[ -f "$market/public.key" && -f "$market/catalog.json" ]] || { echo '请先运行 ./scripts/plugins.sh 生成本机测试市场。' >&2; exit 1; }
    localKey=$(<"$market/public.key")
    [[ -z "$marketKey" || "$marketKey" == "$localKey" ]] || { echo '本机市场公钥不匹配。' >&2; exit 1; }
    marketKey=$localKey
    marketSnapshot="$market/catalog.json"
fi
if [[ ! "$marketKey" =~ '^[A-Za-z0-9+/]{43}=$' || ( "$marketURL" != local && ! "$marketURL" =~ '^https://[a-zA-Z0-9.-]+(:[0-9]+)?(/[a-zA-Z0-9._~/-]*)?$' ) ]]; then
    echo '自定义插件市场需要同时配置 PIMTAP_MARKET_PUBLIC_KEY 和 HTTPS 目录 PIMTAP_MARKET_URL。' >&2
    exit 1
fi
flags=()
if [[ -n "$repo" ]]; then
    ./scripts/sparkle.sh
    flags=(-Xswiftc -DPIMTAP_UPDATES -Xswiftc -F -Xswiftc "$PWD/build/Sparkle"
           -Xlinker -rpath -Xlinker '@executable_path/../Frameworks')
fi
source scripts/macos-sdk.sh
verify_macos_target
/usr/bin/swift build -c release --product PimTap "${macos_flags[@]}" "${flags[@]}"
bin=$(/usr/bin/swift build -c release --show-bin-path "${macos_flags[@]}" "${flags[@]}")
versions=$(xcrun vtool -show-build "$bin/PimTap")
if ! awk -v minimum="$minimum" -v sdk="$sdk" '
    $1 == "minos" { floorOK = ($2 == minimum) }
    $1 == "sdk" { sdkOK = ($2 == sdk) }
    END { exit !(floorOK && sdkOK) }
' <<< "$versions"; then
    echo "PimTap 的最低系统版本或 SDK 不符，预期 macOS $minimum、SDK $sdk。" >&2
    echo "$versions" >&2
    exit 1
fi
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
for lang in en zh-Hans; do
    localized="$contents/Resources/$lang.lproj"
    mkdir -p "$localized"
    install -m 644 "Sources/PimTapLocalization/Resources/$lang.lproj/Localizable.strings" "Resources/$lang.lproj/InfoPlist.strings" "$localized/"
    plutil -lint "$localized"/*.strings
done
/usr/bin/install -m 644 Resources/Info.plist "$contents/Info.plist"
if [[ "$identifier" == org.pimtap.app.dev ]]; then
    plutil -replace CFBundleIdentifier -string "$identifier" "$contents/Info.plist"
    plutil -replace CFBundleName -string "$name" "$contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "$name" "$contents/Info.plist"
fi
plutil -insert PimTapMarketKey -string "$marketKey" "$contents/Info.plist"
plutil -insert PimTapMarketURL -string "$marketURL" "$contents/Info.plist"
if [[ -f "$marketSnapshot" ]]; then
    /usr/bin/install -m 644 "$marketSnapshot" "$contents/Resources/PluginCatalog.json"
fi
if [[ -n "$repo" ]]; then
    mkdir -p "$contents/Frameworks"
    ditto build/Sparkle/Sparkle.framework "$contents/Frameworks/Sparkle.framework"
    /usr/bin/install -m 644 build/Sparkle/LICENSE "$contents/Resources/Sparkle-LICENSE"
    plist="$contents/Info.plist"
    feedName=$(update_feed_name "$(lipo -archs "$bin/PimTap")")
    plutil -insert SUFeedURL -string "https://github.com/$repo/releases/latest/download/$feedName" "$plist"
    plutil -insert SUPublicEDKey -string "$key" "$plist"
    plutil -insert SUScheduledCheckInterval -integer 86400 "$plist"
    for field in SURequireSignedFeed SURequireFeedBundleIdentifier SUVerifyUpdateBeforeExtraction; do
        plutil -insert "$field" -bool YES "$plist"
    done
    for field in SUEnableAutomaticChecks SUAllowsAutomaticUpdates SUAllowsPackageUpdates SUAllowsKeyRotationBeforeExtraction SUSendProfileInfo; do
        plutil -insert "$field" -bool NO "$plist"
    done
fi
/usr/bin/install -m 755 "$bin/PimTap" "$contents/MacOS/PimTap"
/usr/bin/plutil -lint "$contents/Info.plist"
source scripts/package-finder.sh
source scripts/package-power.sh
/usr/bin/codesign --verify --strict --deep "$app"
symbols=$(./scripts/archive-symbols.sh "$app" "$bin/PimTap.dSYM")
echo "已归档调试符号 $symbols"
/usr/bin/install -S -m 644 "$icons/icon_512x512@2x.png" "$preview"
/usr/bin/swift scripts/publish.swift "$stage" "$destination"
/usr/bin/codesign --verify --strict --deep "$destination"
echo "$destination"
