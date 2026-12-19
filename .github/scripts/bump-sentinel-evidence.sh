#!/usr/bin/env bash
# Collect what each bump changes into one redacted text file for the verdict.
#
# Usage: bump-sentinel-evidence.sh
# Env:
#   BUMPS  JSON array of {"ecosystem", "name", "old", "new"}, the bumps output
#          of bump-sentinel-bumps.sh.
#   GH_TOKEN  token that can read the repositories of actions and Nix inputs;
#          passed through to bump-sentinel-fetch-github.sh.
#   MAX_EVIDENCE_BYTES  the largest evidence file, in bytes, that is accepted;
#          also passed through to bump-sentinel-fetch-github.sh.
# Runner: RUNNER_TEMP, GITHUB_OUTPUT.
# Fetches both versions of each bump with bump-sentinel-fetch-cargo.sh, -hex.sh
# or -github.sh (a Nix input is a GitHub repository too), reduces them to the
# changed code with bump-sentinel-evidence-tree.sh, redacts the result with
# bump-sentinel-redact.sh and writes it to $RUNNER_TEMP. Commit messages,
# release notes and documentation are not collected. Nothing is built or run.
# The Nix input NixOS/nixpkgs is not diffed: a range of it is too large for the
# model or a person to read, so it passes on Gate 2 (ahead of the old revision)
# and the repository's own checks, and the evidence only says it was not diffed.
# Output "file" is the path; output "diff" is true when the evidence holds a
# diff, false when nothing that runs changed (only nixpkgs, or only excluded
# files), so that nothing is sent to the model. Evidence that cannot be
# collected, or that is over the limit, fails the step: it is never cut to fit.
set -euo pipefail

: "${BUMPS:?BUMPS is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"
: "${MAX_EVIDENCE_BYTES:?MAX_EVIDENCE_BYTES is required}"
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
             .name, .old, .new] | @tsv' <<<"${BUMPS}")

if [[ -n ${sources} ]]; then
    while IFS=$'\t' read -r ecosystem source name old new; do
        if [[ ${source} == trusted ]]; then
            printf '## %s %s %s -> %s\nnot diffed: %s is a trusted input\n' "${ecosystem}" "${name}" "${old}" "${new}" "${name}" >>"${raw}"
            continue
        fi
        work=$(mktemp -d)
        # set -e does not apply inside the group of an `if`, so && stops it.
        if ! {
            echo "## ${ecosystem} ${name} ${old} -> ${new}" &&
                "${here}/bump-sentinel-fetch-${source}.sh" "${name}" "${old}" "${new}" "${work}" &&
                "${here}/bump-sentinel-evidence-tree.sh" "${ecosystem}" "${work}"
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
if ((bytes > MAX_EVIDENCE_BYTES)); then
    echo "::error::the evidence is ${bytes} bytes, over the limit of ${MAX_EVIDENCE_BYTES}; human review required"
    exit 1
fi

echo "file=${evidence}" | tee -a "${GITHUB_OUTPUT}"
# Only a diff header starts a line with "diff ": a changed line starts with +, - or a space.
if grep -q '^diff ' "${evidence}"; then
    echo "diff=true" | tee -a "${GITHUB_OUTPUT}"
else
    echo "diff=false" | tee -a "${GITHUB_OUTPUT}"
fi
