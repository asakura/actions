#!/usr/bin/env bash
# Turn auto-merge off on a pull request the model could not review.
#
# Usage: bump-sentinel-disable-auto.sh
# Env:
#   PR_NUMBER  pull request number.
#   HEAD_SHA   head commit the run checked.
#   GH_TOKEN   token with pull-requests: write and contents: write.
# Runner: GITHUB_REPOSITORY.
# A run whose HEAD_SHA is no longer the pull request's head (a re-run of an old
# run) changes nothing.
set -euo pipefail

: "${PR_NUMBER:?PR_NUMBER is required}"
: "${HEAD_SHA:?HEAD_SHA is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

current_sha=$(gh api "repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}" --jq '.head.sha')
if [[ ${current_sha} != "${HEAD_SHA}" ]]; then
    echo "the run checked ${HEAD_SHA}, but the pull request head is ${current_sha}; leaving auto-merge alone"
    exit 0
fi

gh pr merge "${PR_NUMBER}" --repo "${GITHUB_REPOSITORY}" --disable-auto
echo "turned auto-merge off"
