#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Add or remove the label that marks a pull request the model could not review.
#
# Usage: bump-sentinel-label.sh
# Env:
#   PR_NUMBER   pull request number.
#   HEAD_SHA    head commit the run checked.
#   UNREVIEWED  "true" adds the label; anything else removes it.
#   GH_TOKEN    token with pull-requests: write.
# Runner: GITHUB_REPOSITORY.
# The label is created, or its color and description reset, before it is added. The commands name the
# repository: the job has no checkout of it for gh to read. A run whose HEAD_SHA is no
# longer the pull request's head (a re-run of an old run) changes nothing.
set -euo pipefail

: "${PR_NUMBER:?PR_NUMBER is required}"
: "${HEAD_SHA:?HEAD_SHA is required}"
: "${UNREVIEWED:?UNREVIEWED is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

# shellcheck source=bump-sentinel-constants.sh
source "$(dirname "$0")/bump-sentinel-constants.sh"

current_sha=$(gh api "repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}" --jq '.head.sha')
if [[ ${current_sha} != "${HEAD_SHA}" ]]; then
    echo "the run checked ${HEAD_SHA}, but the pull request head is ${current_sha}; leaving the label alone"
    exit 0
fi

if [[ ${UNREVIEWED} == true ]]; then
    gh label create "${label}" --repo "${GITHUB_REPOSITORY}" --color d93f0b --description "bump-sentinel: the model could not review this update; review it by hand" --force
    gh pr edit "${PR_NUMBER}" --repo "${GITHUB_REPOSITORY}" --add-label "${label}"
    echo "added the label ${label}"
else
    gh pr edit "${PR_NUMBER}" --repo "${GITHUB_REPOSITORY}" --remove-label "${label}"
    echo "removed the label ${label}"
fi
