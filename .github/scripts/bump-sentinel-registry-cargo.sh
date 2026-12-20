#!/usr/bin/env bash
# Print what is different about the publisher or the build of a crate bump.
#
# Usage: bump-sentinel-registry-cargo.sh NAME OLD NEW
#   NAME  crate name.
#   OLD   version before the bump.
#   NEW   version after the bump.
# Prints one line per problem and nothing when there is none: the new version
# is yanked; the account that published it differs from the one that published
# the old version, by account id, because a login can be renamed and taken by
# someone else (none is a value: a release made by trusted publishing, or by a
# crates.io too old to record it, has no account); the new version has a build
# script or is a proc macro and the old one is not. crates.io asks API clients
# to send a User-Agent that identifies the application and to stay at one
# request per second.
set -euo pipefail

usage="usage: $0 NAME OLD NEW"
if [[ $# -ne 3 ]]; then
    echo "${usage}" >&2
    exit 2
fi
name=${1:?${usage}}
old=${2:?${usage}}
new=${3:?${usage}}

here=$(dirname "$0")

api() {
    sleep 1
    curl --fail --silent --show-error --user-agent bump-sentinel "https://crates.io/api/v1/crates/${name}/$1"
}

# The first call rejects a name that is not a crate name, before it reaches a URL.
old_flags=$("${here}/bump-sentinel-crate-flags.sh" "${name}" "${old}")
new_flags=$("${here}/bump-sentinel-crate-flags.sh" "${name}" "${new}")
old_meta=$(api "${old}")
new_meta=$(api "${new}")

# jq's `// "none"`: a release without an account is data, not an error.
jq -r -n \
    --argjson old "${old_meta}" --argjson new "${new_meta}" \
    --argjson old_flags "${old_flags}" --argjson new_flags "${new_flags}" '
    (if $new.version.yanked then "the new version is yanked" else empty end),
    (if ($old.version.published_by.id // "none") != ($new.version.published_by.id // "none")
     then "publisher changed from \($old.version.published_by.login // "none") to \($new.version.published_by.login // "none")"
     else empty end),
    (if $new_flags.build and ($old_flags.build | not) then "the new version adds a build script" else empty end),
    (if $new_flags.proc_macro and ($old_flags.proc_macro | not) then "the new version becomes a proc macro" else empty end)'
