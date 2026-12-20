#!/usr/bin/env bash
# Extract two revisions of a GitHub repository into DIR/old and DIR/new.
#
# Usage: bump-sentinel-fetch-github.sh NAME OLD NEW DIR
#   NAME  owner/repo, or owner/repo/path for an action in a subdirectory.
#   OLD   tag or revision before the bump.
#   NEW   tag or revision after the bump.
#   DIR   empty directory to extract into.
# Env:
#   GH_TOKEN  token that can read the repository.
#   MAX_TOTAL_EVIDENCE_BYTES  the total evidence limit of bump-sentinel-evidence.sh.
# One compare API call decides whether to download anything. It fails when NEW
# is not ahead of OLD (a floating tag such as v4 moves, so its tree is not the
# one that was pinned), when the range is more than the response holds (250
# commits, 300 files), and when the patches alone are over four times the
# limit: they still hold the documentation and tests that
# bump-sentinel-evidence-tree.sh drops, so only an obviously huge range is
# refused, and the exact limit is checked on the evidence. A range like that
# (nixpkgs) fails here without downloading two full tarballs. Then downloads
# both tarballs and extracts them. Nothing is built or run.
set -euo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"
: "${MAX_TOTAL_EVIDENCE_BYTES:?MAX_TOTAL_EVIDENCE_BYTES is required}"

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

# A name or ref goes into an API path: no "?", "#" or ".." may reach it.
if [[ ! ${repo} =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || ${repo} == *..* ]]; then
    echo "not a GitHub repository: ${repo}" >&2
    exit 1
fi
if [[ ! ${old} =~ ^[A-Za-z0-9_./-]+$ || ! ${new} =~ ^[A-Za-z0-9_./-]+$ || ${old}${new} == *..* ]]; then
    echo "not a tag or revision: ${old} or ${new}" >&2
    exit 1
fi

compare=$(gh api "repos/${repo}/compare/${old}...${new}")

# A file the API leaves without a patch has no `.patch`, so the sum skips it;
# `add` of no patches is null, which jq's `//` turns into 0.
problem=$(jq -r --argjson max "$((MAX_TOTAL_EVIDENCE_BYTES * 4))" '
    ([.files[] | select(.patch != null) | .patch | length] | add // 0) as $patches
    | if .status != "ahead" then "\(.status); the new revision is not ahead of the old one"
      elif .total_commits != (.commits | length) then "\(.total_commits) commits; the API lists \(.commits | length)"
      elif (.files | length) >= 300 then "300 files or more; the API lists at most 300"
      elif $patches > $max then "patches of \($patches) characters, over \($max)"
      else "" end' <<<"${compare}")
if [[ -n ${problem} ]]; then
    echo "${repo} ${old}...${new}: ${problem}" >&2
    exit 1
fi

for pair in "old:${old}" "new:${new}"; do
    side=${pair%%:*}
    ref=${pair#*:}
    mkdir "${dir}/${side}"
    gh api "repos/${repo}/tarball/${ref}" | tar -xz --strip-components=1 -C "${dir}/${side}"
done
