#!/usr/bin/env bash
# Split the evidence into pieces that each fit one model call.
#
# Usage: bump-sentinel-evidence-split.sh EVIDENCE_FILE MAX_BYTES PREFIX
#   EVIDENCE_FILE  evidence of bump-sentinel-evidence.sh.
#   MAX_BYTES      the largest piece, in bytes.
#   PREFIX         the pieces are written to PREFIX.1, PREFIX.2, ...
# Prints the number of pieces. The evidence is cut only where a section starts:
# a line "## " starts a bump, a line "diff " starts a file or a piece of a
# bundle. A bump goes into one piece when it fits in one, and otherwise its
# sections are packed in order, each new piece starting with the bump's "## "
# line so that the model knows which dependency it reads. A section over
# MAX_BYTES, which cannot be cut anywhere else, fails the script: it is never
# cut to fit.
set -euo pipefail

usage="usage: $0 EVIDENCE_FILE MAX_BYTES PREFIX"
if [[ $# -ne 3 ]]; then
    echo "${usage}" >&2
    exit 2
fi
evidence_file=${1:?${usage}}
max_bytes=${2:?${usage}}
prefix=${3:?${usage}}

# LC_ALL=C makes length() count bytes.
LC_ALL=C awk -v max="${max_bytes}" -v prefix="${prefix}" '
    function flush() {
        if (size > 0) {
            pieces++
            printf "%s", buf > (prefix "." pieces)
            close(prefix "." pieces)
        }
        buf = ""
        size = 0
    }
    function put(section) {
        if (size + length(section) > max) {
            flush()
            if (section !~ /^## /) { section = heading section }
        }
        if (length(section) > max) {
            print "a section of " length(section) " bytes is over the limit of " max ": " substr(section, 1, 100) > "/dev/stderr"
            failed = 1
            exit 1
        }
        buf = buf section
        size += length(section)
    }
    function end_bump(   i, whole) {
        for (i = 1; i <= sections; i++) { whole += length(parts[i]) }
        if (size + whole > max && whole <= max) { flush() }
        for (i = 1; i <= sections; i++) { put(parts[i]) }
        sections = 0
    }
    function end_section() {
        if (section == "") { return }
        if (section ~ /^## /) {
            end_bump()
            heading = section
            sub(/\n.*/, "\n", heading)
        }
        parts[++sections] = section
        section = ""
    }
    /^## / || /^diff / { end_section() }
    { section = section $0 "\n" }
    END { if (!failed) { end_section(); end_bump(); flush(); print pieces + 0 } }
' "${evidence_file}"
