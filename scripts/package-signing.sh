# Sourced by package.sh. Fixed local signing is opt-in per Mac. Never use a
# developer identity to sign a release, including unsigned CI release inputs.
local_leaf=''
local_login="$HOME/Library/Keychains/login.keychain-db"

load_dev_identity() {
    local directory="$HOME/Library/Developer/PimTap/DevSigning" saved existing rule
    local pin="$directory/identity.sha1"
    if [[ -e "$directory" || -L "$directory" ]]; then
        if [[ ! -d "$directory" || -L "$directory" || ! -f "$pin" || -L "$pin" ]]; then
            echo '开发证书指纹文件不可用，请检查 ~/Library/Developer/PimTap/DevSigning/identity.sha1。' >&2
            return 1
        fi
        saved=$(<"$pin")
        if [[ ! "$saved" =~ '^[0-9a-f]{40}$' ]] || ! /usr/bin/security find-identity -p codesigning "$local_login" |
              /usr/bin/awk -v leaf="$saved" 'tolower($2) == leaf && /"PimTap Dev Local Signing"/ {found=1} END {exit !found}'; then
            echo '固定开发签名不可用，请检查登录钥匙串和本机证书指纹。已停止打包，保留原应用。' >&2
            return 1
        fi
        local_leaf=$saved
    fi
    if [[ -d "$destination" ]]; then
        existing=$(/usr/bin/codesign -d -r- "$destination" 2>&1) || return 1
        rule="identifier \"org.pimtap.app.dev\" and certificate leaf = H\"$local_leaf\""
        if [[ "$existing" == *'designated => identifier '* && "$existing" != *"designated => $rule" ]]; then
            echo '现有开发版签名与本机配置不符，已停止打包。请先核对原开发证书。' >&2
            return 1
        fi
    fi
    if [[ -z "$local_leaf" ]]; then
        echo '本机未配置固定开发签名。使用临时签名，重新构建后可能需要再次授权。' >&2
    fi
}

# Caller supplies the exact component identifier and any entitlements or flags.
sign_local_component() {
    local bundle=$1 expected=$2 rule actual
    shift 2
    if [[ -z "$local_leaf" ]]; then
        /usr/bin/codesign --force --timestamp=none --sign - "$@" "$bundle"
        return
    fi
    [[ "$identifier" == org.pimtap.app.dev && $(/usr/bin/plutil -extract CFBundleIdentifier raw "$bundle/Contents/Info.plist") == "$expected" ]] || return 1
    rule="identifier \"$expected\" and certificate leaf = H\"$local_leaf\""
    /usr/bin/codesign --force --timestamp=none --keychain "$local_login" --sign "$local_leaf" \
        -r="designated => $rule" "$@" "$bundle"
    /usr/bin/codesign --verify --strict -R="$rule" "$bundle"
    actual=$(/usr/bin/codesign -d -r- "$bundle" 2>&1 | /usr/bin/sed -n 's/^designated => //p')
    [[ "$actual" == "$rule" ]] || return 1
}

if [[ "$identifier" == org.pimtap.app.dev ]]; then load_dev_identity; fi
