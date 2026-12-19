#!/usr/bin/env bash
# Fail on any bump that is not a patch or minor increase within a stable major.
#
# Usage: bump-sentinel-semver.sh
# Env:
#   BUMPS  JSON array of {"ecosystem", "name", "old", "new"}, the bumps output
#          of bump-sentinel-bumps.sh.
#   GH_TOKEN  token that can read the repositories of Nix inputs.
# A bump passes when both versions are plain `MAJOR.MINOR.PATCH` (cargo, Hex)
# or `vMAJOR[.MINOR[.PATCH]]` (github-actions), the major is the same and not
# 0, and the new version is greater. A 0.x version counts as a major bump on
# every change. Build metadata such as `+spec-1.1.0` is ignored, as semver
# orders versions without it. A pre-release and a downgrade exit 1 for human
# review.
# A Nix input has a revision, not a version: it passes when the new revision
# is ahead of the old one on the input's repository, per the compare API, which
# rejects a rewound branch, a force-push and unrelated history. It does not
# say how much changed or whether the commits are safe.
set -euo pipefail

: "${BUMPS:?BUMPS is required}"
: "${GH_TOKEN:?GH_TOKEN is required}"

failed=false

version_failures=$(jq -r '
    # Missing minor and patch of an action tag are 0; capture yields no
    # output for a version that does not match.
    def version($ecosystem):
        if $ecosystem == "github-actions"
        then capture("^v(?<a>[0-9]+)(\\.(?<b>[0-9]+))?(\\.(?<c>[0-9]+))?$")
        else capture("^(?<a>[0-9]+)\\.(?<b>[0-9]+)\\.(?<c>[0-9]+)(\\+[0-9A-Za-z.-]+)?$")
        end
        | [.a, .b, .c] | map(. // "0" | tonumber);

    .[] | . as $bump
    | ([.old | version($bump.ecosystem)]) as $old
    | ([.new | version($bump.ecosystem)]) as $new
    | (
        if .ecosystem == "nix" then empty
        elif ($old | length) == 0 or ($new | length) == 0 then "is not a plain version"
        elif $old[0][0] == 0 then "is a 0.x version, which counts as a major bump"
        elif $new[0][0] != $old[0][0] then "is a major bump"
        elif $new[0] <= $old[0] then "is not an increase"
        else empty
        end
    ) as $reason
    | "\(.ecosystem) \(.name) \(.old) -> \(.new) \($reason); human review required"
' <<<"${BUMPS}")

if [[ -n ${version_failures} ]]; then
    while IFS= read -r line; do
        echo "::error::${line}"
    done <<<"${version_failures}"
    failed=true
fi

nix_bumps=$(jq -r '.[] | select(.ecosystem == "nix") | [.name, .old, .new] | @tsv' <<<"${BUMPS}")

if [[ -n ${nix_bumps} ]]; then
    while IFS=$'\t' read -r name old new; do
        # The compare API answers 404 when a revision is gone from the repository.
        if ! status=$(gh api "repos/${name}/compare/${old}...${new}" --jq .status 2>/dev/null) ||
            [[ ${status} != ahead ]]; then
            echo "::error::nix ${name} ${old} -> ${new} is not ahead of the old revision; human review required"
            failed=true
        fi
    done <<<"${nix_bumps}"
fi

if [[ ${failed} == true ]]; then
    exit 1
fi
