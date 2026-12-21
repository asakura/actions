#!/usr/bin/env bash
# Run `cargo update`, then put every direct dependency of the workspace back.
#
# Usage: cargo-update-transitive.sh
# Needs cargo and jq on PATH, so the caller runs it inside the repository's dev
# shell, from the workspace root. Only transitive dependencies stay updated in
# Cargo.lock; a direct dependency is a decision for a person or a dependency bot.
# A direct dependency whose locked version was yanked can't be put back (cargo refuses
# to select a yanked version), so it stays updated and the step warns.
set -euo pipefail

log=$(mktemp)

direct=$(cargo metadata --format-version 1 |
    jq -r '.workspace_members as $members | .packages[] | select(.id | IN($members[])).dependencies[].name' |
    sort --unique)

cargo update 2>&1 | tee "${log}"

# Lines read `Updating NAME vOLD -> vNEW`; `Downgrading` has the same shape.
awk '$1 == "Updating" || $1 == "Downgrading" { print $2, $3 }' "${log}" |
    while read -r package version; do
        if grep --quiet --line-regexp --fixed-strings "${package}" <<<"${direct}"; then
            echo "reverting direct dependency ${package} to ${version#v}"
            cargo update --package "${package}" --precise "${version#v}" ||
                echo "::warning::${package} stays updated: its locked version ${version#v} can't be selected (yanked)"
        fi
    done
