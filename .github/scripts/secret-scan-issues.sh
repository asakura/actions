#!/usr/bin/env bash
# List the open secret-scan failure issues: issues (not pull requests)
# opened by github-actions[bot] whose body holds MARKER.
#
# Usage: secret-scan-issues.sh
# Env:
#   MARKER             hidden marker that identifies a failure issue.
#   GH_TOKEN           token with issues: read.
#   GITHUB_REPOSITORY  owner/name.
#   GITHUB_OUTPUT      file receiving the outputs.
# Outputs:
#   numbers  JSON array of the issue numbers, ascending; [] when none.
set -euo pipefail

: "${MARKER:?MARKER is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

# An issue created without a body has body null, so it is checked first.
numbers=$(gh api --paginate --slurp "repos/${GITHUB_REPOSITORY}/issues?state=open&per_page=100" |
    jq -c --arg marker "${MARKER}" \
        '[.[][] | select(.pull_request == null and .user.login == "github-actions[bot]" and .body != null and (.body | contains($marker))) | .number] | sort')
echo "numbers=${numbers}" | tee -a "${GITHUB_OUTPUT}"
