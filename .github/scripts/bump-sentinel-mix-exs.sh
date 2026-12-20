#!/usr/bin/env bash
# Fail unless two mix.exs files differ only in the version requirement of
# dependency tuples.
#
# Usage: bump-sentinel-mix-exs.sh BASE HEAD
#   BASE  mix.exs before the pull request.
#   HEAD  mix.exs after it.
# Prints nothing: the resolved versions are in mix.lock. mix.exs is Elixir
# code, so it is compared line by line: both files must have the same number
# of lines, and a line that differs must be a dependency tuple
# `{:name, "requirement", options},` in both files, equal except for the
# requirement string. Any other difference exits 1. A new requirement with no
# upper bound (">" or ">=" without a "<") also exits 1: mix.lock pins the
# version that is reviewed, but the requirement would let any later release in.
set -euo pipefail

usage="usage: $0 BASE HEAD"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
base=${1:?${usage}}
head=${2:?${usage}}

mapfile -t old <"${base}"
mapfile -t new <"${head}"

if ((${#old[@]} != ${#new[@]})); then
    echo "the line count changed" >&2
    exit 1
fi

tuple='^([[:space:]]*\{:[a-z0-9_]+, )"([^"]*)"(.*)$'

for i in "${!old[@]}"; do
    if [[ ${old[i]} == "${new[i]}" ]]; then
        continue
    fi

    if [[ ${old[i]} =~ ${tuple} ]]; then
        before="${BASH_REMATCH[1]}${BASH_REMATCH[3]}"
    else
        echo "line $((i + 1)) is not a dependency tuple" >&2
        exit 1
    fi

    if [[ ${new[i]} =~ ${tuple} ]]; then
        after="${BASH_REMATCH[1]}${BASH_REMATCH[3]}"
        requirement=${BASH_REMATCH[2]}
    else
        echo "line $((i + 1)) is not a dependency tuple" >&2
        exit 1
    fi

    if [[ ${before} != "${after}" ]]; then
        echo "line $((i + 1)) changes more than the requirement" >&2
        exit 1
    fi

    if [[ ${requirement} =~ ^[[:space:]]*\> && ${requirement} != *"<"* ]]; then
        echo "line $((i + 1)) has a requirement with no upper bound" >&2
        exit 1
    fi
done
