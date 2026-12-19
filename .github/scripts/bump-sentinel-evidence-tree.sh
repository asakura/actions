#!/usr/bin/env bash
# Print the code that changed between DIR/old and DIR/new, without the prose.
#
# Usage: bump-sentinel-evidence-tree.sh ECOSYSTEM DIR
#   ECOSYSTEM  cargo, hex, github-actions or nix.
#   DIR        directory holding the extracted trees old/ and new/.
# For each file that differs:
#   - a path that is documentation or never runs for whoever uses the package
#     (see the case below) is deleted from both trees and listed as
#     "excluded: PATH";
#   - whole-line comments are deleted from both versions of a file in a
#     language below and the count is listed as "comments: PATH removed N";
#   - a file that may hold a multi-line string keeps its comments and is listed
#     as "comments: PATH kept ...", because a line that starts like a comment
#     can be data inside the string. A symbolic link is never read.
# Then prints `diff -ruN old new`, which compares a link as a link
# (--no-dereference): without it, a link in an archive to a file on the runner
# would put that file into the output. Nothing is built or run.
#
# What is listed but not removed: a comment after code on the same line and a
# block comment. Only the exclusions are a list of paths; a path nobody listed
# stays in the evidence.
set -euo pipefail

usage="usage: $0 ECOSYSTEM DIR"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
ecosystem=${1:?${usage}}
dir=${2:?${usage}}

cd "${dir}"
find old new \( -type f -o -type l \) -print0 | sed -z -E 's#^(old|new)/##' | sort -zu >paths

while IFS= read -r -d '' path; do
    if [[ -f old/${path} && ! -L old/${path} && -f new/${path} && ! -L new/${path} ]] && cmp -s "old/${path}" "new/${path}"; then
        continue
    fi

    case "${ecosystem}:${path}" in
        *:*.md | *:*.markdown | *:*.rst | *:LICENSE* | *:CHANGELOG* | *:README* | *:COPYING* | *:.github/* | *:docs/* | *:doc/* | \
            cargo:tests/* | cargo:benches/* | cargo:examples/* | cargo:src/bin/* | \
            hex:contents/LICENSE* | hex:contents/CHANGELOG* | hex:contents/README* | hex:contents/COPYING* | \
            hex:contents/.github/* | hex:contents/docs/* | hex:contents/doc/* | \
            hex:contents/test/* | hex:CHECKSUM | \
            github-actions:test/* | github-actions:tests/* | github-actions:__tests__/* | github-actions:__test__/* | \
            nix:test/* | nix:tests/* | nix:__tests__/* | nix:__test__/*)
            echo "excluded: ${path}"
            rm -f "old/${path}" "new/${path}"
            continue
            ;;
        *) ;;
    esac

    # marker starts a comment line. openers matches a line that may open a
    # string spanning lines, where a line that starts like a comment is data.
    case "${path}" in
        *.rs) marker='//' openers='(^|[^a-zA-Z0-9_])r#*"' ;;
        *.js | *.mjs | *.cjs | *.ts) marker='//' openers='`' ;;
        *.ex | *.exs) marker='#' openers='"""|'"'''"'|~[a-zA-Z][^a-zA-Z0-9 ]' ;;
        *.toml) marker='#' openers='"""|'"'''" ;;
        *.nix) marker='#' openers="''" ;;
        *.sh) marker='#' openers='<<' ;;
        *.yml | *.yaml) marker='#' openers='[|>][-+]?[0-9]*[[:space:]]*$' ;;
        *.erl | *.hrl) marker='%' openers='$^' ;;
        *) continue ;;
    esac

    if [[ -L old/${path} || -L new/${path} ]]; then
        continue
    fi

    # Strip both versions or neither: write each to side.stripped first.
    reason=""
    for side in old new; do
        if [[ ! -f ${side}/${path} ]]; then
            continue
        fi
        if grep -Eq -e "${openers}" "${side}/${path}"; then
            reason="a multi-line string may start in ${side}"
            break
        fi
        # in_string: a " is open at the start of the line, so the line is part
        # of a string and is kept. A file whose quotes do not pair up ends with
        # the state open (exit 3) and keeps its comments.
        if ! awk -v marker="${marker}" -v count="${side}.count" '
            {
                if (!in_string && $0 ~ ("^[ \t]*" marker) && $0 !~ /^#!/) { removed++; next }
                code = $0
                gsub(/\\./, "", code)
                gsub(/\047"\047/, "", code)
                if (gsub(/"/, "", code) % 2 == 1) { in_string = !in_string }
                print
            }
            END { print removed + 0 > count; if (in_string) { exit 3 } }
        ' "${side}/${path}" >"${side}.stripped"; then
            reason="the quotes do not pair up in ${side}"
            break
        fi
    done

    if [[ -n ${reason} ]]; then
        echo "comments: ${path} kept (${reason})"
    else
        removed=0
        for side in old new; do
            if [[ -f ${side}/${path} ]]; then
                mv "${side}.stripped" "${side}/${path}"
                removed=$((removed + $(<"${side}.count")))
            fi
        done
        echo "comments: ${path} removed ${removed}"
    fi
done <paths

# diff exits 1 when the trees differ and 2 on trouble.
diff -ruN --no-dereference old new || [[ $? -eq 1 ]]
