#!/usr/bin/env bash
# Fail on a cargo or Hex bump whose publisher or build behaviour changed.
#
# Usage: bump-sentinel-registry.sh
# Env:
#   BUMPS  JSON array of {"ecosystem", "name", "old", "new"}, the bumps output
#          of bump-sentinel-bumps.sh.
# Runs bump-sentinel-registry-cargo.sh or bump-sentinel-registry-hex.sh on each
# bump of that ecosystem; other ecosystems pass. They read registry metadata
# and, for cargo, the Cargo.toml inside the .crate archive; no package code is
# built or run. A registry that cannot be read fails the bump.
set -euo pipefail

: "${BUMPS:?BUMPS is required}"

here=$(dirname "$0")
failed=false

registry_bumps=$(jq -r '.[] | select(.ecosystem == "cargo" or .ecosystem == "hex") | [.ecosystem, .name, .old, .new] | @tsv' <<<"${BUMPS}")

if [[ -n ${registry_bumps} ]]; then
    while IFS=$'\t' read -r ecosystem name old new; do
        if ! problems=$("${here}/bump-sentinel-registry-${ecosystem}.sh" "${name}" "${old}" "${new}"); then
            echo "::error::${ecosystem} ${name} ${old} -> ${new}: the registry could not be read; human review required"
            failed=true
        elif [[ -n ${problems} ]]; then
            while IFS= read -r problem; do
                echo "::error::${ecosystem} ${name} ${old} -> ${new}: ${problem}; human review required"
            done <<<"${problems}"
            failed=true
        fi
    done <<<"${registry_bumps}"
fi

if [[ ${failed} == true ]]; then
    exit 1
fi
