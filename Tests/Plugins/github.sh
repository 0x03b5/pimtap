#!/bin/zsh
# Exercise the export against a copy, leaving the local market untouched.
set -euo pipefail
cd -P "$(dirname "$0")/../.."
work=$(mktemp -d "${TMPDIR:-/tmp}/PimTap market.XXXXXXXX")
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$work"/{build,scripts,Sources/PimTapKit/Plugins}
cp scripts/{plugins.sh,plugin-publisher.swift} "$work/scripts/"
cp Sources/PimTapKit/Plugins/PluginFormat.swift "$work/Sources/PimTapKit/Plugins/"
cp -R build/PluginMarket "$work/build/"
cd "$work"
unset PIMTAP_MARKET_PRIVATE_KEY
export PIMTAP_MARKET_PUBLIC_KEY="$(cat build/PluginMarket/public.key)"
echo unused > build/PluginMarket/obsolete.pimtapplugin
echo private > build/PluginMarket/private.key
out=$(./scripts/plugins.sh --export-github)/$(uname -m)
cmp build/PluginMarket/catalog.json "$out/catalog.json"
files=("$out"/*.pimtapplugin)
for file in $files; do cmp "$file" "build/PluginMarket/${file:t}"; done
[[ ! -e "$out/obsolete.pimtapplugin" && ! -e "$out/private.key" && ! -e "$out/public.key" ]]
if PIMTAP_MARKET_PUBLIC_KEY=$(openssl rand -base64 32) ./scripts/plugins.sh --export-github; then exit 1; fi
echo invalid > "build/PluginMarket/${files[1]:t}"
if ./scripts/plugins.sh --export-github; then exit 1; fi
exports=(build/GitHubMarket.*)
[[ $#exports == 1 ]]
echo 'PASS · GitHub market contains only verified packages and catalog, failed exports stay private'
