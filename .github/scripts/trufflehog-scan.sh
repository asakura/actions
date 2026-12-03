#!/usr/bin/env bash
# Scan every commit of every ref of the git repository in the current
# directory with trufflehog, keeping only credentials it verified as live,
# and print one Markdown line per finding: file, line, commit and detector,
# never the credential. The same lines are written to FINDINGS_FILE.
#
# Usage: trufflehog-scan.sh
# Env:
#   TRUFFLEHOG     path of the trufflehog executable.
#   FINDINGS_FILE  file the finding lines are written to.
# Exits 0 when the scan finished with no finding, 183 on a finding and 1 when
# the scan did not finish. trufflehog's JSON results hold the raw credential,
# so they stay in a temporary file, removed on exit, and only the rendered
# lines are printed and written.
set -euo pipefail

: "${TRUFFLEHOG:?TRUFFLEHOG is required}"
: "${FINDINGS_FILE:?FINDINGS_FILE is required}"

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

status=0
"${TRUFFLEHOG}" git file://. --results=verified --json --no-update --no-color \
    --fail --fail-on-scan-errors >"${work}/results.jsonl" || status=$?

jq -r '"- `\(.SourceMetadata.Data.Git.file)` line \(.SourceMetadata.Data.Git.line) in commit \(.SourceMetadata.Data.Git.commit[0:12]): \(.DetectorName) credential, verified as live"' \
    "${work}/results.jsonl" | tee "${FINDINGS_FILE}"

exit "${status}"
