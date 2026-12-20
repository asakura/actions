#!/usr/bin/env bash
# Write the report of a pull request that a gate or the model stopped.
#
# Usage: bump-sentinel-veto.sh GATE REASONS_FILE
#   GATE          name of what stopped the pull request, for example
#                 "Gate 2, versions".
#   REASONS_FILE  the reasons, one per line, in words a person reads.
# Runner: RUNNER_TEMP.
#
# Writes two files to RUNNER_TEMP:
#   bump-sentinel-veto.md   the comment the report job posts.
#   bump-sentinel-veto.txt  one line of at most 140 characters, the longest a
#                           commit status description may be.
# The reasons come from outside (a dependency's name, a model that read a
# diff), so the comment holds them in a code block with backticks removed,
# which keeps them from becoming markup or pinging anyone.
set -euo pipefail

usage="usage: $0 GATE REASONS_FILE"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
gate=${1:?${usage}}
reasons_file=${2:?${usage}}
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"

{
    echo "### bump-sentinel: stopped by ${gate}"
    echo
    echo 'A person has to review this pull request before it merges. Reasons:'
    echo
    echo '```text'
    tr -d '`' <"${reasons_file}"
    echo '```'
} >"${RUNNER_TEMP}/bump-sentinel-veto.md"

IFS= read -r first <"${reasons_file}"
description="${gate}: ${first}"
printf '%s\n' "${description:0:140}" >"${RUNNER_TEMP}/bump-sentinel-veto.txt"
