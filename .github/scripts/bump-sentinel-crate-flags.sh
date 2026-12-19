#!/usr/bin/env bash
# Print whether a published crate has a build script and is a proc macro.
#
# Usage: bump-sentinel-crate-flags.sh NAME VERSION
#   NAME     crate name.
#   VERSION  crate version.
# Prints {"build": bool, "proc_macro": bool}, read from the Cargo.toml inside
# the .crate archive. Nothing else in the archive is read, and no package code
# is built or run. The name goes into a URL and an archive member path, so it
# must be a crate name: letters, digits, `_` and `-`.
set -euo pipefail

usage="usage: $0 NAME VERSION"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
name=${1:?${usage}}
version=${2:?${usage}}

if [[ ! ${name} =~ ^[A-Za-z0-9_-]+$ ]]; then
    echo "not a crate name: ${name}" >&2
    exit 1
fi

here=$(dirname "$0")

# jq's `// false`: a Cargo.toml without a [lib] table is data, not an error.
curl --fail --silent --show-error --location --user-agent bump-sentinel \
    "https://static.crates.io/crates/${name}/${name}-${version}.crate" |
    tar -xzO "${name}-${version}/Cargo.toml" |
    "${here}/bump-sentinel-toml.sh" |
    jq -c '{build: (.package.build | type == "string"), proc_macro: ((.lib["proc-macro"] // false) == true)}'
