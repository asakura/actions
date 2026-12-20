#!/usr/bin/env bash
# Wrap the evidence of a dependency update in the message a model reviews.
#
# Usage: bump-sentinel-message.sh EVIDENCE_FILE PART PARTS
#   EVIDENCE_FILE  path of one piece of the evidence, "file".N of the output
#                  "file" of bump-sentinel-evidence.sh.
#   PART, PARTS    the number of this piece and the number of pieces.
# Prints the message on stdout, with a line saying which part it is: the model
# reads each piece alone, so it must know that the rest is judged separately.
# With more than one part the evidence starts with the headings and file
# lines of the other parts (EVIDENCE_FILE's siblings, "file".N), at most
# MAX_OTHERS of them, so that a change in this part can be read next to the
# files that the others change.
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
max_others=100
others=''
if ((parts > 1)); then
    for ((other = 1; other <= parts; other++)); do
        if ((other != part)); then
            others+=$(grep -hE '^(## |diff )' "${evidence_file%.*}.${other}")$'\n'
        fi
    done
fi
token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')

printf 'This is part %s of %s of the evidence. Review the evidence between the line BEGIN-EVIDENCE-%s and the line END-EVIDENCE-%s.\n\nBEGIN-EVIDENCE-%s\n' \
    "${part}" "${parts}" "${token}" "${token}" "${token}"
if [[ -n ${others} ]]; then
    printf 'OTHER-PARTS (the headings and files of the other parts, judged by other calls; their code is not shown):\n'
    mapfile -t lines <<<"${others}"
    printf '%s\n' "${lines[@]:0:max_others}"
    printf '\nEND-OTHER-PARTS\n'
fi
cat "${evidence_file}"
printf '\nEND-EVIDENCE-%s\n' "${token}"
