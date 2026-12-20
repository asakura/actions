#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Fail when an earlier run or the sweep vetoed this head commit by the model.
#
# Usage: bump-sentinel-sticky.sh
# Env:
#   HEAD_SHA  head commit of the pull request.
#   GH_TOKEN  token with statuses: read.
# Runner: GITHUB_REPOSITORY, GITHUB_OUTPUT.
# Outputs:
#   sticky  true when the status of the head is a failure whose description
#           starts with "${model_gate}: " or "${sweep_gate}: ". Only a veto of
#           the model stands: a gate depends on the commit and on the network,
#           and a run that failed on a network error is meant to be re-run.
# The model's verdict differs between runs, so a re-run must not turn its veto
# into a pass; a new commit is reviewed again.
set -euo pipefail

: "${HEAD_SHA:?HEAD_SHA is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

here=$(dirname "$0")
# shellcheck source=bump-sentinel-constants.sh
source "${here}/bump-sentinel-constants.sh"

# jq's `// empty`: a commit without a failure status has no description.
# `gh api -f` sends a POST unless the method is given, and this endpoint has no
# POST route.
description=$(gh api "repos/${GITHUB_REPOSITORY}/commits/${HEAD_SHA}/status" --method GET -f per_page=100 \
    --jq "[.statuses[] | select(.context == \"${context}\" and .state == \"failure\")][0].description // empty")
if [[ ${description} == "${model_gate}: "* || ${description} == "${sweep_gate}: "* ]]; then
    echo "sticky=true" | tee -a "${GITHUB_OUTPUT}"
    echo "::error::the model asked for human review of ${HEAD_SHA} in an earlier run; a new commit is reviewed again"
    exit 1
fi
