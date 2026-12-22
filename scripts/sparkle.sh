#!/bin/zsh
# Keep ordinary source builds offline. Verify the cached archive on every use.
set -euo pipefail
cd "$(dirname "$0")/.."
version=2.11.0
sha=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
archive="build/Sparkle-$version.tar.xz"
mkdir -p build
if [[ ! -f "$archive" ]]; then
    download=$(mktemp "$PWD/build/.sparkle.XXXXXXXX")
    trap 'rm -f "$download"' EXIT
    curl --proto '=https' --proto-redir '=https' -fsSL --retry 2 --max-time 180 \
        "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$download"
    echo "$sha  $download" | shasum -a 256 -c - >/dev/null
    mv "$download" "$archive"
fi
echo "$sha  $archive" | shasum -a 256 -c - >/dev/null
mkdir -p build/Sparkle
tar -xf "$archive" -C build/Sparkle Sparkle.framework bin LICENSE
