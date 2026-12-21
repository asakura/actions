#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Review the dependency-bot pull requests that bump-sentinel held as pending.
#
# Usage: bump-sentinel-sweep.sh OWNER MODEL BOTS
#   OWNER  GitHub user or organization whose open pull requests are reviewed.
#   MODEL  model id passed to claude.
#   BOTS   JSON array of the app names of the bots whose pull requests are
#          reviewed, such as ["dependabot","renovate"]: names without "[bot]"
#          or "app/". It must match the input trusted-bots of the workflow.
# Needs gh (logged in, with repo scope), jq and a signed-in claude on PATH.
# Runs on a person's machine, not on a runner.
# Takes the open pull requests of OWNER that a bot of BOTS opened and
# bump-sentinel labelled bump-sentinel:unreviewed (a person's pull request
# with that label is never touched), and reviews each with
# bump-sentinel-sweep-pr.sh. First it posts the success verdict on pull requests
# that no bot opened and GitHub held for approval (bump-sentinel-sweep-clear.sh).
# Exits 1 when any step got no answer from claude or failed.
set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "usage: $0 OWNER MODEL BOTS" >&2
    exit 2
fi

owner=$1
model=$2
bots=$3
here=$(realpath "$(dirname "$0")")

failed=0
"${here}/bump-sentinel-sweep-clear.sh" "${owner}" "${bots}" || failed=1
# shellcheck source=bump-sentinel-constants.sh
source "${here}/bump-sentinel-constants.sh"
apps=$(jq -r '.[]' <<<"${bots}")
for bot in ${apps}; do
    author=app/${bot}
    pulls=$(gh search prs --owner "${owner}" --state open --author "${author}" \
        --label "${label}" --json repository,number \
        --jq '.[] | "\(.repository.nameWithOwner) \(.number)"')
    while read -r repository number; do
        [[ -n ${repository} ]] || continue
        "${here}/bump-sentinel-sweep-pr.sh" "${repository}" "${number}" "${model}" "${bots}" || failed=1
    done <<<"${pulls}"
done
exit "${failed}"
