#!/usr/bin/env bash
# Scan commits of the git repository in the current directory with gitleaks
# and print one Markdown line per finding: file, line, commit and rule, never
# the secret. The same lines are written to FINDINGS_FILE.
#
# Usage: gitleaks-scan.sh
# Env:
#   GITLEAKS       path of the gitleaks executable.
#   LOG_OPTS       git log options that select the commits, such as
#                  base..head or --all.
#   FINDINGS_FILE  file the finding lines are written to; it is emptied
#                  first, so it exists, empty, when the scan stops early.
# Exits 0 when the scan finished with no finding, 1 on a finding or when the
# scan did not finish. gitleaks' own log goes to stderr. gitleaks exits 0 when
# git itself fails (a missing base commit or object) and only logs an ERR
# line, so an ERR line counts as a scan that did not finish.
set -euo pipefail

: "${GITLEAKS:?GITLEAKS is required}"
: "${LOG_OPTS:?LOG_OPTS is required}"
: "${FINDINGS_FILE:?FINDINGS_FILE is required}"
: >"${FINDINGS_FILE}"

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

status=0
"${GITLEAKS}" git --log-opts="${LOG_OPTS}" --redact --no-banner --no-color \
    --exit-code=1 --report-format=json --report-path="${work}/report.json" . \
    2>"${work}/log" || status=$?
cat "${work}/log" >&2

if grep -qE '^[^ ]+ ERR ' "${work}/log"; then
    echo "gitleaks logged errors, so the scan did not finish" >&2
    status=1
fi

# gitleaks writes no report when it stops early, for example on an invalid
# .gitleaks.toml.
if [[ -f "${work}/report.json" ]]; then
    jq -r '.[] | "- `\(.File)` line \(.StartLine) in commit \(.Commit[0:12]): \(.RuleID) (\(.Description))"' \
        "${work}/report.json" | tee "${FINDINGS_FILE}"
fi

exit "${status}"
