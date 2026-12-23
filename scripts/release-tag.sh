#!/bin/bash
set -euo pipefail
tag=$1
version=$2
if [[ ! $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z-]+(\.[0-9A-Za-z-]+)*)?$ ||
      ${tag%%-*} != "v$version" ]]; then
    echo "Expected v$version or a prerelease such as v$version-beta.1" >&2
    exit 1
fi
