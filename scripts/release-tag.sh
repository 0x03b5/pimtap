#!/bin/bash
set -euo pipefail
tag=$1
version=$2
if [[ ! $tag =~ ^v[0-9]+\.[0-9]+\.[0-9]+(-beta\.[1-9][0-9]*)?$ ||
      ${tag%%-*} != "v$version" || ( $# -eq 3 && "$tag" != "v$version${3:+-$3}" ) ]]; then
    echo "Expected v$version or a prerelease such as v$version-beta.1" >&2
    exit 1
fi
