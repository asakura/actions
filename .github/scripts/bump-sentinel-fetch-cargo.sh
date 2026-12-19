#!/usr/bin/env bash
# Extract two published versions of a crate into DIR/old and DIR/new.
#
# Usage: bump-sentinel-fetch-cargo.sh NAME OLD NEW DIR
#   NAME  crate name.
#   OLD   version before the bump.
#   NEW   version after the bump.
#   DIR   empty directory to extract into.
# Downloads both .crate archives from static.crates.io and extracts them.
# Nothing is built or run.
set -euo pipefail

usage="usage: $0 NAME OLD NEW DIR"
if [[ $# -ne 4 ]]; then
    echo "${usage}" >&2
    exit 2
fi
name=${1:?${usage}}
old=${2:?${usage}}
new=${3:?${usage}}
dir=${4:?${usage}}

if [[ ! ${name} =~ ^[A-Za-z0-9_-]+$ ]]; then
    echo "not a crate name: ${name}" >&2
    exit 1
fi
if [[ ! ${old} =~ ^[A-Za-z0-9.+-]+$ || ! ${new} =~ ^[A-Za-z0-9.+-]+$ ]]; then
    echo "not a crate version: ${old} or ${new}" >&2
    exit 1
fi

for pair in "old:${old}" "new:${new}"; do
    side=${pair%%:*}
    version=${pair#*:}
    mkdir "${dir}/${side}"
    curl --fail --silent --show-error --location --user-agent bump-sentinel \
        "https://static.crates.io/crates/${name}/${name}-${version}.crate" |
        tar -xz --strip-components=1 -C "${dir}/${side}"
done
