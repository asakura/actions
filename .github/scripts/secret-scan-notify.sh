#!/usr/bin/env bash
# Keep the single secret-scan failure issue in sync with a full-history scan
# of the default branch. Nothing is deleted: an issue is closed only after a
# comment saying why.
#
# Usage: secret-scan-notify.sh
# Env:
#   SCAN_RESULT        result of the full-history job: success or failure.
#   ISSUES             JSON array of the open failure issue numbers,
#                      ascending.
#   REPORT             Markdown text of the findings (failure only; empty
#                      after a pass).
#   ISSUE_TITLE        title of a new failure issue.
#   MARKER             hidden marker that identifies a failure issue.
#   RUN_URL            URL of this run.
#   GH_TOKEN           token with contents: read and issues: write.
#   GITHUB_REPOSITORY  owner/name.
#   GITHUB_REF         github.ref.
#   GITHUB_SHA         github.sha.
# When GITHUB_SHA is no longer the head of GITHUB_REF, a newer run owns the
# issue, so nothing changes. Otherwise:
#   success  comments on every open issue that the findings are gone and
#            closes it as completed.
#   failure  comments the report on the lowest open issue, or creates one,
#            and closes every other open issue as its duplicate.
set -euo pipefail

: "${SCAN_RESULT:?SCAN_RESULT is required}"
: "${ISSUES:?ISSUES is required}"
: "${ISSUE_TITLE:?ISSUE_TITLE is required}"
: "${MARKER:?MARKER is required}"
: "${RUN_URL:?RUN_URL is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_REF:?GITHUB_REF is required}"
: "${GITHUB_SHA:?GITHUB_SHA is required}"

head_sha=$(gh api "repos/${GITHUB_REPOSITORY}/commits/${GITHUB_REF}" --jq .sha)
if [[ ${head_sha} != "${GITHUB_SHA}" ]]; then
    echo "run commit ${GITHUB_SHA} is not the head of ${GITHUB_REF} (${head_sha}); leaving issues unchanged"
    exit 0
fi

issues=()
listing=$(jq -r '.[]' <<<"${ISSUES}")
if [[ -n ${listing} ]]; then
    mapfile -t issues <<<"${listing}"
fi

if [[ ${SCAN_RESULT} == success ]]; then
    body="The full-history secret scan of ${GITHUB_SHA} passed: ${RUN_URL}

The findings reported here are gone: removed from history, allowlisted, or (trufflehog) the credential no longer verifies. If a real secret was exposed, it must already have been rotated."
    for number in "${issues[@]}"; do
        gh issue comment --repo "${GITHUB_REPOSITORY}" "${number}" --body "${body}"
        echo "commented on #${number}"
        gh issue close --repo "${GITHUB_REPOSITORY}" "${number}" --reason completed
        echo "closed #${number} as completed"
    done
    exit 0
fi

: "${REPORT:?REPORT is required after a failed scan}"
body="The full-history secret scan of ${GITHUB_SHA} failed: ${RUN_URL}

${REPORT}"
if [[ ${#issues[@]} -eq 0 ]]; then
    url=$(gh issue create --repo "${GITHUB_REPOSITORY}" --title "${ISSUE_TITLE}" --body "${body}

${MARKER}")
    echo "created ${url}"
    exit 0
fi

keep=${issues[0]}
gh issue comment --repo "${GITHUB_REPOSITORY}" "${keep}" --body "${body}"
echo "commented on #${keep}"
for number in "${issues[@]:1}"; do
    gh issue comment --repo "${GITHUB_REPOSITORY}" "${number}" --body "Duplicate of #${keep}"
    echo "commented on #${number}"
    gh issue close --repo "${GITHUB_REPOSITORY}" "${number}" --reason "not planned"
    echo "closed #${number} as a duplicate of #${keep}"
done
