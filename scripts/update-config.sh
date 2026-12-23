# Sourced by the macOS packager and feed signer. Only public information belongs here.
repo=${PIMTAP_UPDATE_REPOSITORY:-0x03b5/pimtap}
key=${PIMTAP_UPDATE_PUBLIC_KEY:-}
if [[ "$repo" == 0x03b5/pimtap ]]; then
    officialKey='sRH32R0po8bYEOlDVj6ivZW8b+HB8Ol5duwAwbGtP9I='
    [[ -z "$key" || "$key" == "$officialKey" ]] || { echo 'PimTap 更新公钥不匹配。' >&2; exit 1; }
    key=$officialKey
elif [[ "$repo" == off && -z "$key" ]]; then
    repo=''
elif [[ ! "$repo" =~ '^[A-Za-z0-9][A-Za-z0-9-]*/[A-Za-z0-9_.-]+$' || "$repo" == */. || "$repo" == */.. || ! "$key" =~ '^[A-Za-z0-9+/]{43}=$' ]]; then
    echo '自定义更新来源需要有效的 PIMTAP_UPDATE_REPOSITORY（owner/repo）和 PIMTAP_UPDATE_PUBLIC_KEY。' >&2
    exit 1
fi

update_feed_name() {
    case "$1" in
        arm64) echo appcast.xml ;;
        x86_64) echo appcast-x86_64.xml ;;
        *) echo "不支持的更新架构：$1" >&2; return 1 ;;
    esac
}
