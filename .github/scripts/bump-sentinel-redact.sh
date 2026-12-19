#!/usr/bin/env bash
# Replace token-shaped strings and PEM private key bodies with [REDACTED].
#
# Usage: bump-sentinel-redact.sh < EVIDENCE > REDACTED
# Redacts GitHub tokens (ghp_, gho_, ghu_, ghs_, ghr_, github_pat_), Anthropic
# keys (sk-ant-), AWS access key ids (AKIA) and Slack tokens (xox). The list is
# not exhaustive: the evidence comes from public packages and repositories, so
# this keeps a token that was committed by mistake out of the request.
# Between a PEM "BEGIN ... PRIVATE KEY" line and its "END" line, each line that
# is only base64 (after an optional diff prefix) becomes [REDACTED PRIVATE KEY];
# any other line stays, so code placed between the markers is still shown. A
# BEGIN line with no END exits 1: the rest of the evidence would be taken for a
# key body.
set -euo pipefail

sed -E \
    -e 's/gh[pousr]_[A-Za-z0-9]{36,}/[REDACTED]/g' \
    -e 's/github_pat_[A-Za-z0-9_]{22,}/[REDACTED]/g' \
    -e 's/sk-ant-[A-Za-z0-9_-]{20,}/[REDACTED]/g' \
    -e 's/AKIA[0-9A-Z]{16}/[REDACTED]/g' \
    -e 's/xox[abprs]-[A-Za-z0-9-]{10,}/[REDACTED]/g' |
    awk '
        /-----BEGIN [A-Z ]*PRIVATE KEY-----/ { in_key = 1; print; next }
        /-----END [A-Z ]*PRIVATE KEY-----/ { in_key = 0; print; next }
        in_key && $0 ~ /^[-+ ]?[A-Za-z0-9+\/=]+$/ { print "[REDACTED PRIVATE KEY]"; next }
        { print }
        END { if (in_key) { exit 1 } }
    ' || {
    echo "::error::a private key in the evidence has no end line; human review required"
    exit 1
}
