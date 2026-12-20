#!/usr/bin/env bash
# Print the system prompt for one message.
#
# Usage: bump-sentinel-prompt.sh MESSAGE_FILE
#   MESSAGE_FILE  path of the message, output of bump-sentinel-message.sh.
# The prompt is .github/bump-sentinel-prompt/core.txt, then one file of
# ecosystem/ for each ecosystem that has a "## ECOSYSTEM NAME OLD -> NEW"
# heading in the message, then bundle.txt when the message has a note of a
# JavaScript bundle (a line that starts with "bundle:", "removed:",
# "requires:" or "unparsed:", or a TypeScript file), native.txt when a C or C++
# source, a Makefile or a CMake file changed, and scripts.txt when a shell,
# Python, Perl or PowerShell script or a Dockerfile changed. A model reads
# rules only for the code it is shown. The rules of the ecosystem and of the
# core always apply; a file kind only adds rules, so a file name chosen by an
# attacker can add a section and never remove one. The ecosystem files are the table of ecosystems: a heading whose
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
if grep -qE '^(bundle|removed|requires|unparsed): |^diff .*\.(ts|mts|cts|tsx)$' "${message_file}"; then
    printf '\n'
    cat "${dir}/bundle.txt"
fi
if grep -qE '^diff .*(\.(c|h|cc|cpp|cxx|hpp)|/Makefile|/CMakeLists\.txt)$' "${message_file}"; then
    printf '\n'
    cat "${dir}/native.txt"
fi
if grep -qE '^diff .*(\.(sh|bash|py|pl|ps1)|/Dockerfile[^/ ]*)$' "${message_file}"; then
    printf '\n'
    cat "${dir}/scripts.txt"
fi
