#!/usr/bin/env bash
# Wrap the evidence of a dependency update in the message a model reviews.
#
# Usage: bump-sentinel-message.sh EVIDENCE_FILE
#   EVIDENCE_FILE  path of the evidence, output "file" of bump-sentinel-evidence.sh.
# Prints the message on stdout. The evidence sits between two lines that carry
# a random token, so text inside it cannot close the block; the system prompt
# (.github/bump-sentinel-prompt.txt) tells the model the block is untrusted data.
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: $0 EVIDENCE_FILE" >&2
    exit 2
fi

evidence_file=$1
token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')

printf 'Review the evidence between the line BEGIN-EVIDENCE-%s and the line END-EVIDENCE-%s.\n\nBEGIN-EVIDENCE-%s\n' \
    "${token}" "${token}" "${token}"
cat "${evidence_file}"
printf '\nEND-EVIDENCE-%s\n' "${token}"
