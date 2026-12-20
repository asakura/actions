#!/usr/bin/env bash
# Print the system prompt for one message.
#
# Usage: bump-sentinel-prompt.sh MESSAGE_FILE
#   MESSAGE_FILE  path of the message, output of bump-sentinel-message.sh.
# The prompt is .github/bump-sentinel-prompt/core.txt, then one file of
# ecosystem/ for each ecosystem that has a "## ECOSYSTEM NAME OLD -> NEW"
# heading in the message, then bundle.txt when the message has a note of a
# JavaScript bundle (a line that starts with "bundle:", "removed:",
# "requires:" or "unparsed:"). A model reads rules only for the code it is
# shown. The ecosystem files are the table of ecosystems: a heading whose
# ecosystem has no file adds nothing, and bump-sentinel-evidence.sh fails
# before then for an ecosystem it cannot read.
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: $0 MESSAGE_FILE" >&2
    exit 2
fi

message_file=$1
dir="$(dirname "$0")/../bump-sentinel-prompt"

cat "${dir}/core.txt"
for file in "${dir}"/ecosystem/*.txt; do
    name=${file##*/}
    name=${name%.txt}
    if grep -q "^## ${name} " "${message_file}"; then
        printf '\n'
        cat "${file}"
    fi
done
if grep -qE '^(bundle|removed|requires|unparsed): ' "${message_file}"; then
    printf '\n'
    cat "${dir}/bundle.txt"
fi
