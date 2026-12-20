#!/usr/bin/env bash
# Print the code that changed between DIR/old and DIR/new, without the prose.
#
# Usage: bump-sentinel-evidence-tree.sh ECOSYSTEM NAME DIR MAX_UNIT_BYTES
#   ECOSYSTEM  cargo, hex, github-actions or nix.
#   NAME       the bumped package: owner/repo, or owner/repo/path for an action
#              or reusable workflow in a subdirectory.
#   DIR        directory holding the extracted trees old/ and new/.
#   MAX_UNIT_BYTES  the largest piece of a JavaScript file kept whole.
# For each file that differs:
#   - a path that is documentation or never runs for whoever uses the package
#     (see the case below) is deleted from both trees and listed as
#     "excluded: PATH", unless a file that stays loads it as code (an
#     include!, include_str! or build script in Rust, Code.eval_file or
#     File.read in Elixir, import or readFile in Nix, a main:, run: or uses:
#     line in an action), which keeps it in the evidence. The documentation
#     names (README, LICENSE, CHANGELOG, COPYING, with an optional extension)
#     match a top-level file only, never a directory or a longer name. A bumped action or reusable workflow that lives under
#     .github/ is code that runs for its callers, so for it the files it can
#     reach stay: .github/scripts/, .github/actions/ and the bumped file;
#   - a JavaScript file (*.js, *.mjs, *.cjs) is replaced on both sides by the
#     directory PATH.units/, one file per module of the bundle and per piece
#     of the code around the modules, with a changed module under the same
#     name on both sides. bump-sentinel-bundle.py prints what it dropped
#     ("bundle:", "removed:", "requires:", "unparsed:" lines);
#   - whole-line comments are deleted from both versions of a file in a
#     language below and the count is listed as "comments: PATH removed N";
#   - a file that may hold a multi-line string keeps its comments and is listed
#     as "comments: PATH kept ...", because a line that starts like a comment
#     can be data inside the string. A symbolic link is never read.
# Then prints `diff -ruN old new`, and exits 1 when it shows a binary file
# that is not an image, a font or a PDF, which compares a link as a link
# (--no-dereference): without it, a link in an archive to a file on the runner
# would put that file into the output. Nothing is built or run.
#
# What is listed but not removed: a comment after code on the same line and a
# block comment. Only the exclusions are a list of paths; a path nobody listed
# stays in the evidence.
set -euo pipefail

usage="usage: $0 ECOSYSTEM NAME DIR MAX_UNIT_BYTES"
if [[ $# -ne 4 ]]; then
    echo "${usage}" >&2
    exit 2
fi
ecosystem=${1:?${usage}}
name=${2:?${usage}}
dir=${3:?${usage}}
max_unit_bytes=${4:?${usage}}
here=$(cd "$(dirname "$0")" && pwd)

# The file inside the repository that a bumped action or workflow runs from,
# when it is under .github/; empty otherwise.
used=""
if [[ ${ecosystem} == github-actions && ${name} =~ ^[^/]+/[^/]+/(\.github/.*)$ ]]; then
    used=${BASH_REMATCH[1]}
fi

# by_name PATH: prints "excluded" when the name alone says the file is
# documentation or a test that never runs for whoever uses the package. The documentation names
# match the file itself (README, README.md, LICENSE-MIT), never a directory or
# a file that merely starts with them.
top=""
if [[ ${ecosystem} == hex ]]; then top="contents/"; fi
doc_name="^${top}(LICENSE|CHANGELOG|README|COPYING)([.-][^/]*)?\$"
by_name() {
    local path=$1
    if [[ ${path} =~ ${doc_name} ]]; then
        echo excluded
        return
    fi
    case "${ecosystem}:${path}" in
        *:*.md | *:*.markdown | *:*.rst | cargo:docs/* | cargo:doc/* | nix:docs/* | nix:doc/* | github-actions:docs/* | github-actions:doc/* | \
            cargo:.github/* | nix:.github/* | \
            cargo:tests/* | cargo:benches/* | cargo:examples/* | cargo:src/bin/* | \
            hex:contents/.github/* | hex:contents/docs/* | hex:contents/doc/* | \
            hex:contents/test/* | hex:CHECKSUM | \
            github-actions:test/* | github-actions:tests/* | github-actions:__tests__/* | github-actions:__test__/* | \
            nix:test/* | nix:tests/* | nix:__tests__/* | nix:__test__/*)
            echo excluded
            ;;
        *) ;;
    esac
}

# A file name may hold a newline, and a line of this script's output that
# starts with "excluded: " or "comments: " is read as a note: a name with a
# control character is printed escaped (bash %q), on one line.
show_path() {
    if [[ $1 == *[[:cntrl:]]* ]]; then
        printf '%q' "$1"
    else
        printf '%s' "$1"
    fi
}

cd "${dir}"
find old new \( -type f -o -type l \) -print0 | sed -z -E 's#^(old|new)/##' | sort -zu >paths

# loaders.txt: the parts of lines, from both trees, that load another file as
# code. Only files that stay are read, in the languages of the ecosystem; a
# link is never followed. A line that loads a file as documentation
# (#![doc = include_str!("../README.md")], @moduledoc File.read!("README.md"))
# is not a loader.
case "${ecosystem}" in
    cargo) sources='\.(rs|toml)$' loader='include(_str|_bytes)?![[:space:]]*\(|#!?\[path[[:space:]]*=|^[[:space:]]*build[[:space:]]*=' ;;
    hex) sources='\.(ex|exs|erl|hrl)$' loader='Code\.(eval|require|compile)_file|import_file|EEx\.[a-z_]*file|File\.read|embed_templates' ;;
    nix) sources='\.nix$' loader='import[[:space:]]|readFile|callPackage' ;;
    github-actions) sources='\.(ya?ml|sh)$' loader='^[[:space:]]*(-[[:space:]]*)?(main|pre|post|run|uses):|^[[:space:]]*(source|\.)[[:space:]]|(bash|exec)[[:space:]]' ;;
    *)
        echo "unknown ecosystem: ${ecosystem}" >&2
        exit 2
        ;;
esac
while IFS= read -r -d '' path; do
    named=$(by_name "${path}")
    if [[ ${path} =~ ${sources} && ${path} != .github/* && -z ${named} ]]; then
        for side in old new; do
            if [[ -f ${side}/${path} && ! -L ${side}/${path} ]]; then printf '%s\0' "${side}/${path}"; fi
        done
    fi
done <paths >sources.list
# xargs exits 123 when grep found nothing in some file.
xargs -0 -r grep -hoE -e ".{0,100}(${loader}).{0,200}" <sources.list >loaders.all || [[ $? -eq 123 ]]
grep -vE 'doc[[:space:]]*=|@(moduledoc|doc|typedoc)' loaders.all >loaders.txt || [[ $? -eq 1 ]]

while IFS= read -r -d '' path; do
    if [[ -f old/${path} && ! -L old/${path} && -f new/${path} && ! -L new/${path} ]] && cmp -s "old/${path}" "new/${path}"; then
        continue
    fi

    # A file that stays loads nothing by its name alone: the match is on the
    # file name, so it keeps more than it must, never less.
    named=$(by_name "${path}")
    if [[ -n ${named} ]] && ! grep -qF -e "${path##*/}" loaders.txt; then
        echo "excluded: $(show_path "${path}")"
        rm -f "old/${path}" "new/${path}"
        continue
    fi

    case "${ecosystem}:${path}" in
        github-actions:.github/*)
            if [[ -z ${used} || ! (${path} == .github/scripts/* || ${path} == .github/actions/* || ${path} == "${used}") ]]; then
                echo "excluded: $(show_path "${path}")"
                rm -f "old/${path}" "new/${path}"
                continue
            fi
            ;;
        *) ;;
    esac

    case "${path}" in
        *.js | *.mjs | *.cjs)
            # A side that is missing or a link is read as empty: a link is
            # never followed, and the diff below shows it as a link.
            old=/dev/null new=/dev/null
            if [[ -f old/${path} && ! -L old/${path} ]]; then old=old/${path}; fi
            if [[ -f new/${path} && ! -L new/${path} ]]; then new=new/${path}; fi
            if [[ ${old} != /dev/null || ${new} != /dev/null ]]; then
                mkdir -p "old/${path}.units" "new/${path}.units"
                python3 -I "${here}/bump-sentinel-bundle.py" "$(show_path "${path}")" "${old}" "${new}" \
                    "old/${path}.units" "new/${path}.units" "${max_unit_bytes}"
                if [[ ${old} != /dev/null ]]; then rm "${old}"; fi
                if [[ ${new} != /dev/null ]]; then rm "${new}"; fi
                continue
            fi
            ;;
        *) ;;
    esac

    # marker starts a comment line. openers matches a line that may open a
    # string spanning lines, where a line that starts like a comment is data.
    case "${path}" in
        *.rs) marker='//' singles=0 openers='(^|[^a-zA-Z0-9_])r#*"|/\*' ;;
        *.ts) marker='//' singles=0 openers='`|/\*' ;;
        *.ex | *.exs) marker='#' singles=0 openers='"""|'"'''"'|~[a-zA-Z][^a-zA-Z0-9 ]' ;;
        *.toml) marker='#' singles=0 openers='"""|'"'''" ;;
        *.nix) marker='#' singles=0 openers="''" ;;
        *.sh) marker='#' singles=1 openers='<<' ;;
        *.yml | *.yaml) marker='#' singles=1 openers='[|>][-+]?[0-9]*[[:space:]]*$' ;;
        *.erl | *.hrl) marker='%' singles=0 openers='$^' ;;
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
        # A multi-line string has a line with a quote that is never closed on
        # that line, so a line that starts like a comment can be data only in
        # a file where some line has an odd number of quotes. Such a line
        # that is not itself a comment (exit 3) keeps the file's comments: a
        # quote inside a trailing comment would otherwise flip a tracker
        # that follows the quotes from line to line. Escaped quotes and a
        # quote character in quotes ('"') do not count; singles is 1 where
        # ' also quotes (shell, YAML).
        if ! awk -v marker="${marker}" -v singles="${singles}" -v count="${side}.count" '
            {
                if ($0 ~ ("^[ \t]*" marker) && $0 !~ /^#!/) { removed++; next }
                code = $0
                gsub(/\\./, "", code)
                gsub(/\047"\047/, "", code)
                if (gsub(/"/, "", code) % 2 == 1) { odd = 1 }
                if (singles == 1 && gsub(/\047/, "", code) % 2 == 1) { odd = 1 }
                print
            }
            END { print removed + 0 > count; if (odd) { exit 3 } }
        ' "${side}/${path}" >"${side}.stripped"; then
            reason="a line of ${side} has an odd number of quotes"
            break
        fi
    done

    if [[ -n ${reason} ]]; then
        echo "comments: $(show_path "${path}") kept (${reason})"
    else
        removed=0
        for side in old new; do
            if [[ -f ${side}/${path} ]]; then
                mv "${side}.stripped" "${side}/${path}"
                removed=$((removed + $(<"${side}.count")))
            fi
        done
        echo "comments: $(show_path "${path}") removed ${removed}"
    fi
done <paths

# diff exits 1 when the trees differ and 2 on trouble.
diff -ruN --no-dereference old new >tree.diff || [[ $? -eq 1 ]]
cat tree.diff

# diff shows a binary file as "Binary files A and B differ": there is nothing
# to read. An image or a font cannot run; anything else (a .wasm module, a
# native library, an archive, a file nobody can name) is code nobody can
# review, so the bump needs a person.
binary=$(sed -n -E 's/^Binary files (.*) and (.*) differ$/\1/p' tree.diff | grep -ivE '\.(png|jpe?g|gif|ico|webp|bmp|woff2?|ttf|otf|eot|pdf)$' || [[ $? -eq 1 ]])
if [[ -n ${binary} ]]; then
    echo "unreviewable: a binary file changed: ${binary}" >&2
    exit 1
fi
