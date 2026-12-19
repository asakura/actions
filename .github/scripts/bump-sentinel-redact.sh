#!/usr/bin/env bash
# Replace token-shaped strings with [REDACTED] and fail on a private key.
#
# Usage: bump-sentinel-redact.sh < EVIDENCE > REDACTED
# Redacts GitHub tokens (ghp_, gho_, ghu_, ghs_, ghr_, github_pat_), Anthropic
# keys (sk-ant-), AWS access key ids (AKIA) and Slack tokens (xox). The list is
# not exhaustive: the evidence comes from public packages and repositories, so
# this keeps a token that was committed by mistake out of the request.
# A line with a PEM private key header exits 1, because a key's body cannot be
# found by matching one line.
set -euo pipefail

if ! sed -E \
    -e '/-----BEGIN [A-Z ]*PRIVATE KEY-----/Q1' \
    -e 's/gh[pousr]_[A-Za-z0-9]{36,}/[REDACTED]/g' \
    -e 's/github_pat_[A-Za-z0-9_]{22,}/[REDACTED]/g' \
    -e 's/sk-ant-[A-Za-z0-9_-]{20,}/[REDACTED]/g' \
    -e 's/AKIA[0-9A-Z]{16}/[REDACTED]/g' \
    -e 's/xox[abprs]-[A-Za-z0-9-]{10,}/[REDACTED]/g'; then
    echo "::error::the evidence holds a private key; human review required"
    exit 1
fi
