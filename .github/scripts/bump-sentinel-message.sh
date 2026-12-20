#!/usr/bin/env bash
# Wrap the evidence of a dependency update in the message a model reviews.
#
# Usage: bump-sentinel-message.sh EVIDENCE_FILE PART PARTS
#   EVIDENCE_FILE  path of one piece of the evidence, "file".N of the output
#                  "file" of bump-sentinel-evidence.sh.
#   PART, PARTS    the number of this piece and the number of pieces.
# Prints the message on stdout, with a line saying which part it is: the model
# reads each piece alone, so it must know that the rest is judged separately.
# The evidence sits between two lines that carry
# a random token, so text inside it cannot close the block; the system prompt
# (.github/bump-sentinel-prompt.txt) tells the model the block is untrusted data.
set -euo pipefail

usage="usage: $0 EVIDENCE_FILE PART PARTS"
if [[ $# -ne 3 ]]; then
    echo "${usage}" >&2
    exit 2
fi

evidence_file=${1:?${usage}}
part=${2:?${usage}}
parts=${3:?${usage}}
token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')

printf 'This is part %s of %s of the evidence. Review the evidence between the line BEGIN-EVIDENCE-%s and the line END-EVIDENCE-%s.\n\nBEGIN-EVIDENCE-%s\n' \
    "${part}" "${parts}" "${token}" "${token}" "${token}"
cat "${evidence_file}"
printf '\nEND-EVIDENCE-%s\n' "${token}"
