#!/usr/bin/env bash
# Collect what each bump changes into one redacted text file for the verdict.
#
# Usage: bump-sentinel-evidence.sh
# Env:
#   BUMPS  JSON array of {"ecosystem", "name", "old", "new"} (an action also has
#          "old_sha" and "new_sha"), the bumps output of bump-sentinel-bumps.sh.
#   GH_TOKEN  token that can read the repositories of actions and Nix inputs;
#          passed through to bump-sentinel-fetch-github.sh.
#   MAX_EVIDENCE_BYTES  the largest piece of evidence one model call gets, in
#          bytes.
#   MAX_TOTAL_EVIDENCE_BYTES  the largest evidence file, in bytes, that is
#          accepted; also passed through to bump-sentinel-fetch-github.sh.
#   MAX_UNIT_BYTES  the largest piece of a JavaScript file kept whole, passed
#          to bump-sentinel-evidence-tree.sh.
# Runner: RUNNER_TEMP, GITHUB_OUTPUT.
# Fetches both versions of each bump with bump-sentinel-fetch-cargo.sh, -hex.sh
# or -github.sh (a Nix input is a GitHub repository too). An action is fetched
# by the SHA it is pinned to, not by its tag, and the new SHA must be the commit
# the new tag points to (bump-sentinel-verify-pin.sh): what is reviewed is what
# runs. Only the new side is checked: the old one is already merged. reduces them to the
# changed code with bump-sentinel-evidence-tree.sh, redacts the result with
# bump-sentinel-redact.sh and writes it to $RUNNER_TEMP. Commit messages,
# release notes and documentation are not collected. Nothing is built or run.
# The Nix input NixOS/nixpkgs is not diffed: a range of it is too large for the
# model or a person to read, so it passes on Gate 2 (ahead of the old revision)
# and the repository's own checks, and the evidence only says it was not diffed.
# The evidence is split into pieces of at most MAX_EVIDENCE_BYTES with
# bump-sentinel-evidence-split.sh; output "chunks" is their number and the
# pieces are "file".1, "file".2, and so on. Output "file" is the path; output "diff" is true when the evidence holds a
# diff, false when nothing that runs changed (only nixpkgs, or only excluded
# files), so that nothing is sent to the model. Evidence that cannot be
# collected, or that is over a limit, fails the step: it is never cut to fit.
set -euo pipefail

: "${BUMPS:?BUMPS is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${MAX_EVIDENCE_BYTES:?MAX_EVIDENCE_BYTES is required}"
: "${MAX_TOTAL_EVIDENCE_BYTES:?MAX_TOTAL_EVIDENCE_BYTES is required}"
: "${MAX_UNIT_BYTES:?MAX_UNIT_BYTES is required}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

here=$(dirname "$0")
raw=$(mktemp)
evidence="${RUNNER_TEMP}/bump-sentinel-evidence.txt"
failed=false

# jq's `//`: an ecosystem missing from the table is absent data, reported by
# error() so that no bump is skipped.
sources=$(jq -r '
    {"cargo": "cargo", "hex": "hex", "github-actions": "github", "nix": "github"} as $source
    | .[] | [.ecosystem,
             (if .ecosystem == "nix" and .name == "NixOS/nixpkgs" then "trusted"
              else $source[.ecosystem] // error("no evidence source for \(.ecosystem)") end),
             .name, .old, .new,
             (if .ecosystem == "github-actions" then .old_sha else .old end),
             (if .ecosystem == "github-actions" then .new_sha else .new end)] | @tsv' <<<"${BUMPS}")

if [[ -n ${sources} ]]; then
    while IFS=$'\t' read -r ecosystem source name old new old_ref new_ref; do
        if [[ ${source} == trusted ]]; then
            printf '## %s %s %s -> %s\nnot diffed: %s is a trusted input\n' "${ecosystem}" "${name}" "${old}" "${new}" "${name}" >>"${raw}"
            continue
        fi
        work=$(mktemp -d)
        # set -e does not apply inside the group of an `if`, so && stops it.
        if ! {
            echo "## ${ecosystem} ${name} ${old} -> ${new}" &&
                { [[ ${ecosystem} != github-actions ]] || "${here}/bump-sentinel-verify-pin.sh" "${name}" "${new}" "${new_ref}"; } &&
                "${here}/bump-sentinel-fetch-${source}.sh" "${name}" "${old_ref}" "${new_ref}" "${work}" &&
                "${here}/bump-sentinel-evidence-tree.sh" "${ecosystem}" "${name}" "${work}" "${MAX_UNIT_BYTES}"
        } >>"${raw}"; then
            echo "::error::${ecosystem} ${name} ${old} -> ${new}: the changes could not be collected; human review required"
            failed=true
        fi
    done <<<"${sources}"
fi

if [[ ${failed} == true ]]; then
    exit 1
fi

"${here}/bump-sentinel-redact.sh" <"${raw}" >"${evidence}"

bytes=$(wc -c <"${evidence}")
if ((bytes > MAX_TOTAL_EVIDENCE_BYTES)); then
    echo "::error::the evidence is ${bytes} bytes, over the limit of ${MAX_TOTAL_EVIDENCE_BYTES}; human review required"
    exit 1
fi

if ! chunks=$("${here}/bump-sentinel-evidence-split.sh" "${evidence}" "${MAX_EVIDENCE_BYTES}" "${evidence}"); then
    echo "::error::the evidence cannot be split into pieces of ${MAX_EVIDENCE_BYTES} bytes; human review required"
    exit 1
fi

echo "file=${evidence}" | tee -a "${GITHUB_OUTPUT}"
echo "chunks=${chunks}" | tee -a "${GITHUB_OUTPUT}"
# Only a diff header starts a line with "diff ": a changed line starts with +, - or a space.
if grep -q '^diff ' "${evidence}"; then
    has_diff=true
else
    has_diff=false
fi
echo "diff=${has_diff}" | tee -a "${GITHUB_OUTPUT}"
