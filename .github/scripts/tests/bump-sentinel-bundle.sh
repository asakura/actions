#!/usr/bin/env bash
# Test bump-sentinel-bundle.py on small bundles: what it keeps, what it drops
# and what it notes. Needs esbuild in PATH.
# shellcheck source-path=SCRIPTDIR
set -euo pipefail

tests=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=lib/check.sh
source "${tests}/lib/check.sh"

# shellcheck disable=SC2329 # called through check.
# reduce OLD NEW MAX: the notes, then the file names written for each side.
reduce() {
    local old=$1 new=$2 max=${3:?MAX is required}
    rm -rf "${tmp}/o" "${tmp}/n"
    mkdir "${tmp}/o" "${tmp}/n"
    python3 -I "${tests}/../bump-sentinel-bundle.py" b.js "${old}" "${new}" "${tmp}/o" "${tmp}/n" "${max}"
    local names
    names=$(find "${tmp}/o" -type f -printf '%f\n' | sort | tr '\n' ' ')
    echo "old: ${names}"
    names=$(find "${tmp}/n" -type f -printf '%f\n' | sort | tr '\n' ' ')
    echo "new: ${names}"
}

# webpack OUT TAIL [ID BODY]...: write an ncc-style bundle to OUT, its modules in order.
webpack() {
    local out=$1 tail=$2 sep=''
    shift 2
    {
        printf 'module.exports = (() => {\nvar __webpack_modules__ = ({\n\n'
        while (($# > 0)); do
            printf '%s/***/ %s:\n/***/ (function(module, __unused, __nccwpck_require__) {\n\n%s\n\n/***/ })' "${sep}" "$1" "$2"
            sep=$',\n\n'
            shift 2
        done
        printf '\n\n/******/ });\n%s\n' "${tail}"
    } >"${out}"
}

tail='/* runtime */ var cache = {}; function __nccwpck_require__(id) { return cache[id]; }'
add=$'const a = __nccwpck_require__(200);\n// a comment\nmodule.exports = function add(x) { return a + x; };'
one='module.exports = 41;'
two='module.exports = 42;'
units4='bundle: b.js has 4 units, 4 before; 0 to read, 0 removed'

webpack "${tmp}/base.js" "${tail}" 100 "${add}" 200 "${one}"
check "an identical bundle leaves nothing" \
    "${units4}"$'\nold: \nnew: ' \
    reduce "${tmp}/base.js" "${tmp}/base.js" 250000

# A release renumbers modules and rewrites comments.
renamed=$'const a = __nccwpck_require__(9);\n/* other comment */\nmodule.exports = function add(x) { return a + x; };'
webpack "${tmp}/new.js" "${tail}" 7 "${renamed}" 9 "${one}"
check "renumbered ids and other comments leave nothing" \
    "${units4}"$'\nold: \nnew: ' \
    reduce "${tmp}/base.js" "${tmp}/new.js" 250000

webpack "${tmp}/new.js" "${tail}" 100 "${add/a + x/a * x}" 200 "${one}"
check "a changed module is written on both sides under one name" \
    'bundle: b.js has 4 units, 4 before; 1 to read, 0 removed'$'\nold: m100.js \nnew: m100.js ' \
    reduce "${tmp}/base.js" "${tmp}/new.js" 250000

webpack "${tmp}/new.js" "${tail/{\};/{\}; steal();}" 100 "${add}" 200 "${one}"
check "a changed runtime tail is read" \
    'bundle: b.js has 4 units, 4 before; 1 to read, 0 removed'$'\nold: tail.js \nnew: tail.js ' \
    reduce "${tmp}/base.js" "${tmp}/new.js" 250000

# The runtime tail holds the entry point, which requires a module by id.
entry="${tail} module.exports = __nccwpck_require__(100);"
webpack "${tmp}/entry.js" "${entry}" 100 "${add}" 200 "${one}"
webpack "${tmp}/new.js" "${entry/100/200}" 100 "${add}" 200 "${one}"
check "a require in the tail is compared too" \
    $'bundle: b.js has 4 units, 4 before; 0 to read, 0 removed\nrequires: b.js unit tail requires now [\'m200/\'], before [\'m100/\']\nold: \nnew: ' \
    reduce "${tmp}/entry.js" "${tmp}/new.js" 250000

# A module that repeats another one is not the same as before: it runs twice.
webpack "${tmp}/new.js" "${tail}" 100 "${add}" 200 "${one}" 400 "${one}"
check "a copy of an unchanged module is read" \
    $'bundle: b.js has 5 units, 4 before; 1 to read, 0 removed\nold: \nnew: m400.js ' \
    reduce "${tmp}/base.js" "${tmp}/new.js" 250000

# The ids are normalized, so a require of another module is a note.
webpack "${tmp}/three.js" "${tail}" 100 "${add}" 200 "${one}" 300 "${two}"
rewired=${add/200/300}
webpack "${tmp}/new.js" "${tail}" 100 "${rewired}" 200 "${one}" 300 "${two}"
check "a require of another module is a note, not a unit" \
    $'bundle: b.js has 5 units, 5 before; 0 to read, 0 removed\nrequires: b.js unit m100/ requires now [\'m300/\'], before [\'m200/\']\nold: \nnew: ' \
    reduce "${tmp}/three.js" "${tmp}/new.js" 250000

# Two calls that swap their targets print the same text.
pair=$'const a = __nccwpck_require__(200);\nconst b = __nccwpck_require__(300);\nmodule.exports = [a, b];'
webpack "${tmp}/pair.js" "${tail}" 100 "${pair}" 200 "${one}" 300 "${two}"
swapped=$'const a = __nccwpck_require__(300);\nconst b = __nccwpck_require__(200);\nmodule.exports = [a, b];'
webpack "${tmp}/new.js" "${tail}" 100 "${swapped}" 200 "${one}" 300 "${two}"
check "requires that swap their targets are a note" \
    $'bundle: b.js has 5 units, 5 before; 0 to read, 0 removed\nrequires: b.js unit m100/ requires the same modules in another order or count\nold: \nnew: ' \
    reduce "${tmp}/pair.js" "${tmp}/new.js" 250000

webpack "${tmp}/strings.js" "${tail}" '"./a.js"' "${add/200/\"./b.js\"}" '"./b.js"' "${one}" '"./c.js"' "${two}"
webpack "${tmp}/new.js" "${tail}" '"./a.js"' "${add/200/\"./c.js\"}" '"./b.js"' "${one}" '"./c.js"' "${two}"
check "a require by string id is compared too" \
    $'bundle: b.js has 5 units, 5 before; 0 to read, 0 removed\nrequires: b.js unit m"./a.js"/ requires now [\'m"./c.js"/\'], before [\'m"./b.js"/\']\nold: \nnew: ' \
    reduce "${tmp}/strings.js" "${tmp}/new.js" 250000

webpack "${tmp}/new.js" "${tail}" 100 "${add}" 200 "${one}" 400 'fetch("https://example.com/x" + process.env.TOKEN);'
check "a removed module is listed by name, a new one is written whole" \
    $'bundle: b.js has 5 units, 5 before; 1 to read, 1 removed\nremoved: b.js unit m300/\nold: \nnew: m400.js ' \
    reduce "${tmp}/three.js" "${tmp}/new.js" 250000

# A module esbuild cannot parse is read as written; unchanged, it is not read.
broken='module.exports = ((;'
webpack "${tmp}/broken.js" "${tail}" 100 "${add}" 200 "${broken}"
check "an unchanged module that does not parse is not read" \
    "${units4}"$'\nold: \nnew: ' \
    reduce "${tmp}/broken.js" "${tmp}/broken.js" 250000
webpack "${tmp}/new.js" "${tail}" 100 "${add}" 200 'module.exports = ((;;'
check "a changed module that does not parse is written as it is" \
    $'bundle: b.js has 4 units, 4 before; 1 to read, 0 removed\nunparsed: b.js unit m200/ is kept as written\nold: m200.js \nnew: m200.js ' \
    reduce "${tmp}/broken.js" "${tmp}/new.js" 250000

# Regions of a rolldown bundle, in a module of a bundle: a nested bundle.
regions=$'//#region a.js\nconst a = 1; // one\n//#endregion\n//#region b.js\nconst b = a + 1;\n//#endregion'
webpack "${tmp}/nested.js" "${tail}" 100 "${add}" 200 "${regions}"
webpack "${tmp}/new.js" "${tail}" 100 "${add}" 200 "${regions/a + 1/a + 2}"
check "a nested bundle is split and a changed region is written" \
    $'bundle: b.js has 6 units, 6 before; 1 to read, 0 removed\nold: m200_R_b.js.js \nnew: m200_R_b.js.js ' \
    reduce "${tmp}/nested.js" "${tmp}/new.js" 250000

# An esbuild bundle, split at its "// path" lines.
mkdir "${tmp}/src"
printf 'import { x } from "./util.js";\nconsole.log(x);\n' >"${tmp}/src/main.js"
printf 'export const x = 1;\n' >"${tmp}/src/util.js"
(cd "${tmp}/src" && esbuild main.js --bundle --format=esm --outfile="../e1.js" --log-level=error)
printf 'export const x = 2;\n' >"${tmp}/src/util.js"
(cd "${tmp}/src" && esbuild main.js --bundle --format=esm --outfile="../e2.js" --log-level=error)
check "an esbuild bundle is split at its module comments" \
    $'bundle: b.js has 2 units, 2 before; 1 to read, 0 removed\nold: E_util.js.js \nnew: E_util.js.js ' \
    reduce "${tmp}/e1.js" "${tmp}/e2.js" 250000

# A unit over the limit is split into its top-level statements.
long=$'var one = 1;\nfunction two() { return 2; }\nvar one = 3;\nfunction last() { return "last"; }'
webpack "${tmp}/old.js" "${tail}" 100 "${long}" 200 "${one}"
webpack "${tmp}/new.js" "${tail}" 100 "${long/= 3/= 4}" 200 "${one}"
check "an oversized module is read by statement, a repeated name included" \
    $'bundle: b.js has 8 units, 8 before; 1 to read, 0 removed\nold: m100_S_one__2.js \nnew: m100_S_one__2.js ' \
    reduce "${tmp}/old.js" "${tmp}/new.js" 20

check "the wrong number of arguments is refused" \
    $'usage: bump-sentinel-bundle.py LABEL OLD NEW OLD_DIR NEW_DIR MAX_UNIT_BYTES\n[exit status 2]' \
    python3 -I "${tests}/../bump-sentinel-bundle.py" b.js

exit "${failed}"
