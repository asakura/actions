#!/usr/bin/env bash
# Extract two published versions of a Hex package into DIR/old and DIR/new.
#
# Usage: bump-sentinel-fetch-hex.sh NAME OLD NEW DIR
#   NAME  package name.
#   OLD   version before the bump.
#   NEW   version after the bump.
#   DIR   empty directory to extract into.
# Downloads both tarballs from repo.hex.pm and extracts them: the outer tar
# (VERSION, CHECKSUM, metadata.config, contents.tar.gz) into DIR/old and
# DIR/new, and the package files into contents/ of each. Nothing is built or
# run.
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

if [[ ! ${name} =~ ^[a-z][a-z0-9_]*$ ]]; then
    echo "not a Hex package name: ${name}" >&2
    exit 1
fi

for pair in "old:${old}" "new:${new}"; do
    side=${pair%%:*}
    version=${pair#*:}
    mkdir "${dir}/${side}" "${dir}/${side}/contents"
    curl --fail --silent --show-error --location --user-agent bump-sentinel \
        "https://repo.hex.pm/tarballs/${name}-${version}.tar" |
        tar -x -C "${dir}/${side}"
    tar -xz -f "${dir}/${side}/contents.tar.gz" -C "${dir}/${side}/contents"
    rm "${dir}/${side}/contents.tar.gz"
done
