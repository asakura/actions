#!/usr/bin/env bash
# Fail unless a pinned commit is the one its version tag points to.
#
# Usage: bump-sentinel-verify-pin.sh NAME TAG SHA
#   NAME  owner/repo, or owner/repo/path for an action in a subdirectory.
#   TAG   the tag of the `# vX.Y.Z` comment of the pin.
#   SHA   the commit the `uses:` line pins.
# Env:
#   GH_TOKEN  token that can read the repository.
# The evidence of an action is the code at SHA, so SHA must be what the tag
# says it is: GitHub serves a commit of a fork under the parent repository's
# name, and a tag can be moved, so a SHA that the tag does not point to may be
# code nobody reviewed under a tag that was. An annotated tag is followed to its commit.
set -euo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"

usage="usage: $0 NAME TAG SHA"
if [[ $# -ne 3 ]]; then
    echo "${usage}" >&2
    exit 2
fi
name=${1:?${usage}}
tag=${2:?${usage}}
sha=${3:?${usage}}

owner=${name%%/*}
rest=${name#*/}
repo=${owner}/${rest%%/*}

# A name or tag goes into an API path: no "?", "#" or ".." may reach it.
if [[ ! ${repo} =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ || ${repo} == *..* ]]; then
    echo "not a GitHub repository: ${repo}" >&2
    exit 1
fi
if [[ ! ${tag} =~ ^v[0-9]+(\.[0-9]+){0,2}$ ]]; then
    echo "not a version tag: ${tag}" >&2
    exit 1
fi

tagged=$(gh api "repos/${repo}/commits/refs/tags/${tag}" --jq .sha)
if [[ ${tagged} != "${sha}" ]]; then
    echo "${repo}: the tag ${tag} points to ${tagged}, but the pin is ${sha}" >&2
    exit 1
fi
