#!/usr/bin/env bash
# Start the workflows that GitHub did not run on a pull request a workflow opened.
#
# Usage: bump-sentinel-sweep-wake.sh OWNER
#   OWNER  GitHub user or organization whose open pull requests are woken.
# Needs gh (logged in, with repo scope). Runs on a person's machine, not on a
# runner.
# GitHub holds the runs of a pull request that github-actions opened with
# GITHUB_TOKEN (conclusion action_required until someone approves them), and a
# workflow added after the pull request was opened has no run on its head. The
# head then lacks required contexts, among them the one of the bump-sentinel
# workflow, which reports a verdict of its own for every pull request. For each
# open pull request that app/github-actions opened, whose base branch requires
# a context the head has not reported, this script:
#   - does nothing while a run on the head is still going;
#   - approves the held runs, which are code of that same repository's branch;
#   - otherwise closes and reopens the pull request, once per head, which fires
#     the `reopened` trigger as the signed-in person. A conflicting pull request
#     is skipped, because GitHub starts no run for one.
# It never posts a status itself, and it touches no pull request that another
# author opened.
set -euo pipefail

usage="usage: $0 OWNER"
if [[ $# -ne 1 ]]; then
    echo "${usage}" >&2
    exit 2
fi
owner=${1:?${usage}}

pulls=$(gh search prs --owner "${owner}" --state open --limit 1000 --author app/github-actions \
    --json repository,number --jq '.[] | "\(.repository.nameWithOwner) \(.number)"')

while read -r repository number; do
    [[ -n ${repository} ]] || continue
    pull=$(gh api "repos/${repository}/pulls/${number}" --jq '"\(.head.sha) \(.base.ref) \(.mergeable_state)"')
    read -r head base state <<<"${pull}"

    # GitHub answers 404 for a branch without protection, which has no required
    # context.
    if ! required=$(gh api "repos/${repository}/branches/${base}/protection/required_status_checks" --jq '.contexts[]' 2>/dev/null); then
        continue
    fi
    # `gh api -f` sends a POST unless the method is given, and these endpoints have no POST route.
    statuses=$(gh api "repos/${repository}/commits/${head}/status" --method GET -f per_page=100 --jq '.statuses[].context')
    checks=$(gh api "repos/${repository}/commits/${head}/check-runs" --method GET -f per_page=100 --jq '.check_runs[].name')
    missing=$(grep -vxFf <(printf '%s\n' "${statuses}" "${checks}") <<<"${required}" || true)
    [[ -n ${missing} ]] || continue

    runs=$(gh api "repos/${repository}/actions/runs" --method GET -f head_sha="${head}" -f per_page=100 \
        --jq '.workflow_runs[] | "\(.id) \(.status) \(.conclusion)"')
    if grep -q ' \(queued\|in_progress\|waiting\|pending\|requested\) ' <<<"${runs}"; then
        echo "${repository}#${number}: runs are going"
        continue
    fi
    held=$(awk '$3 == "action_required" { print $1 }' <<<"${runs}")
    if [[ -n ${held} ]]; then
        while read -r run; do
            echo "${repository}#${number}: approve run ${run}"
            gh api --method POST "repos/${repository}/actions/runs/${run}/approve" >/dev/null
        done <<<"${held}"
        continue
    fi

    if [[ ${state} == dirty ]]; then
        echo "${repository}#${number}: conflicts with ${base}, GitHub starts no run for it"
        continue
    fi
    # A reopen that did not make the contexts appear would otherwise repeat on
    # every sweep.
    reopened=$(gh api "repos/${repository}/issues/${number}/events" --paginate \
        --jq '.[] | select(.event == "reopened") | .created_at' | tail -n 1)
    committed=$(gh api "repos/${repository}/commits/${head}" --jq '.commit.committer.date')
    if [[ ${reopened} > "${committed}" ]]; then
        echo "${repository}#${number}: still missing ${missing//$'\n'/, } after a reopen"
        continue
    fi
    echo "${repository}#${number}: reopen, missing ${missing//$'\n'/, }"
    gh api --method PATCH "repos/${repository}/pulls/${number}" -f state=closed >/dev/null
    gh api --method PATCH "repos/${repository}/pulls/${number}" -f state=open >/dev/null
done <<<"${pulls}"
