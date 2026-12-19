#!/usr/bin/env bash
# Extract two revisions of a GitHub repository into DIR/old and DIR/new.
#
# Usage: bump-sentinel-fetch-github.sh NAME OLD NEW DIR
#   NAME  owner/repo, or owner/repo/path for an action in a subdirectory.
#   OLD   tag or revision before the bump.
#   NEW   tag or revision after the bump.
#   DIR   empty directory to extract into.
# Fails when NEW is not ahead of OLD per the compare API: a floating tag such
# as v4 moves, so its tree is not the one that was pinned. Then downloads both
# tarballs and extracts them. Nothing is built or run.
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

owner=${name%%/*}
rest=${name#*/}
repo=${owner}/${rest%%/*}

status=$(gh api "repos/${repo}/compare/${old}...${new}" --jq .status)
if [[ ${status} != ahead ]]; then
    echo "${repo} ${old}...${new}: ${status}; the new revision is not ahead of the old one" >&2
    exit 1
fi

for pair in "old:${old}" "new:${new}"; do
    side=${pair%%:*}
    ref=${pair#*:}
    mkdir "${dir}/${side}"
    gh api "repos/${repo}/tarball/${ref}" | tar -xz --strip-components=1 -C "${dir}/${side}"
done
