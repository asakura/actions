#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Post the success verdict on open pull requests that no dependency bot opened.
#
# Usage: bump-sentinel-sweep-clear.sh OWNER BOTS
#   OWNER  GitHub user or organization whose open pull requests are settled.
#   BOTS   JSON array of the app names of the bots whose pull requests the
#          workflow reviews, such as ["dependabot","renovate"]; it must match
#          the input trusted-bots of the workflow.
# Needs gh (logged in, with repo scope). Runs on a person's machine, not on a
# runner.
# Gate 0 of bump-sentinel.yml ends the review early for a pull request whose
# author is not a bot of trusted-bots, and its status job posts success. That
# workflow does not start for a pull request that GitHub holds for approval
# (runs are action_required, for example one a workflow opened with
# GITHUB_TOKEN), so the head has no status and the required check never
# reports. This script posts the same status for such a pull request: only
# when the base branch requires the context, the author is not a bot of BOTS and the head has no status of that context. A
# pull request of a bot of BOTS is never touched.
set -euo pipefail

usage="usage: $0 OWNER BOTS"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
owner=${1:?${usage}}
bots=${2:?${usage}}
here=$(dirname "$0")
# shellcheck source=bump-sentinel-constants.sh
source "${here}/bump-sentinel-constants.sh"
bot_authors=$(jq -r 'map("app/" + . | @json) | join(",")' <<<"${bots}")

pulls=$(gh search prs --owner "${owner}" --state open --limit 1000 --json repository,number,author \
    --jq ".[] | select(.author.login | IN(${bot_authors}) | not)
          | \"\(.repository.nameWithOwner) \(.number)\"")

while read -r repository number; do
    [[ -n ${repository} ]] || continue
    pull=$(gh api "repos/${repository}/pulls/${number}" --jq '"\(.head.sha) \(.base.ref)"')
    read -r head base <<<"${pull}"

    # GitHub answers 404 for a branch without protection, which has no required
    # context.
    if ! required=$(gh api "repos/${repository}/branches/${base}/protection/required_status_checks" --jq '.contexts[]' 2>/dev/null); then
        continue
    fi
    grep -qxF "${context}" <<<"${required}" || continue

    # `gh api -f` sends a POST unless the method is given, and this endpoint has no POST route.
    posted=$(gh api "repos/${repository}/commits/${head}/status" --method GET -f per_page=100 --jq '.statuses[].context')
    if grep -qxF "${context}" <<<"${posted}"; then
        continue
    fi

    echo "${repository}#${number}: nothing to review"
    gh api --method POST "repos/${repository}/statuses/${head}" \
        -f state=success -f context="${context}" \
        -f description='Not a dependency bot pull request: nothing to review (posted by the sweep)' >/dev/null
done <<<"${pulls}"
