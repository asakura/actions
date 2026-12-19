#!/usr/bin/env bash
# Print what is different about the publisher or the build of a Hex bump.
#
# Usage: bump-sentinel-registry-hex.sh NAME OLD NEW
#   NAME  package name.
#   OLD   version before the bump.
#   NEW   version after the bump.
# Prints one line per problem and nothing when there is none: the new release
# is retired; its publisher differs from the old release's; its build_tools
# differ.
set -euo pipefail

usage="usage: $0 NAME OLD NEW"
if [[ $# -ne 3 ]]; then
    echo "${usage}" >&2
    exit 2
fi
name=${1:?${usage}}
old=${2:?${usage}}
new=${3:?${usage}}

release() {
    curl --fail --silent --show-error --user-agent bump-sentinel "https://hex.pm/api/packages/${name}/releases/$1"
}

old_meta=$(release "${old}")
new_meta=$(release "${new}")

# jq's `// "none"`: a release without a publisher is data, not an error.
jq -r -n --argjson old "${old_meta}" --argjson new "${new_meta}" '
    (if $new.retirement != null then "the new release is retired" else empty end),
    (if ($old.publisher.username // "none") != ($new.publisher.username // "none")
     then "publisher changed from \($old.publisher.username // "none") to \($new.publisher.username // "none")"
     else empty end),
    (if ($old.meta.build_tools | sort) != ($new.meta.build_tools | sort)
     then "build tools changed from \($old.meta.build_tools | join(",")) to \($new.meta.build_tools | join(","))"
     else empty end)'
