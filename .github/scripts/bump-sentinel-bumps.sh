#!/usr/bin/env bash
# List the dependency bumps a pull request makes, and fail on any change that
# is not a plain bump.
#
# Usage: bump-sentinel-bumps.sh
# Env:
#   PR_NUMBER  pull request number.
#   BASE_SHA   base branch commit of the pull request event.
#   HEAD_SHA   head commit of the pull request.
#   GH_TOKEN   token with contents: read and pull-requests: read.
# Runner: GITHUB_REPOSITORY, GITHUB_OUTPUT.
# Outputs:
#   bumps  JSON array of {"ecosystem", "name", "old", "new"} (an action also has
#          "old_sha" and "new_sha"), one per bumped package or action, from the bump-sentinel-*.sh script of each file.
# Every changed file must be modified, not added, removed or renamed, and must
# be one a script handles: Cargo.toml, Cargo.lock, mix.exs, mix.lock,
# flake.lock, and workflow or action files. A manifest or lockfile of any other
# ecosystem, and flake.nix, exit 1 as an unsupported ecosystem. Both versions
# of each file come from the contents API, at the merge base and at the head,
# so the pull request is never checked out. The merge base is where the pull
# request branched off, which BASE_SHA may be ahead of. A changed Cargo.toml
# needs a changed Cargo.lock in the same pull request, and a changed mix.exs a
# changed mix.lock (a workspace or umbrella keeps its lockfile in another
# directory, so any lockfile of the ecosystem counts): without it a new
# requirement resolves to no reviewed version, and no bump is listed for it.
set -euo pipefail

: "${PR_NUMBER:?PR_NUMBER is required}"
: "${BASE_SHA:?BASE_SHA is required}"
: "${HEAD_SHA:?HEAD_SHA is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"

here=$(dirname "$0")
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

merge_base=$(gh api "repos/${GITHUB_REPOSITORY}/compare/${BASE_SHA}...${HEAD_SHA}" --jq .merge_base_commit.sha)

fetch() {
    gh api -H "Accept: application/vnd.github.raw+json" \
        "repos/${GITHUB_REPOSITORY}/contents/$1?ref=$2" >"$3"
}

files=$(gh api --paginate "repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}/files" \
    --jq '.[] | [.status, .filename] | @tsv')

failed=false
changed=" "

while IFS=$'\t' read -r status file; do
    if [[ ${status} != modified ]]; then
        echo "::error file=${file}::file is ${status}, not modified; human review required"
        failed=true
        continue
    fi

    case "${file}" in
        .github/*)
            script=bump-sentinel-workflow.sh
            ;;
        *)
            case "${file##*/}" in
                Cargo.lock) script=bump-sentinel-cargo-lock.sh ;;
                Cargo.toml) script=bump-sentinel-cargo-toml.sh ;;
                mix.lock) script=bump-sentinel-mix-lock.sh ;;
                mix.exs) script=bump-sentinel-mix-exs.sh ;;
                flake.lock) script=bump-sentinel-flake-lock.sh ;;
                *)
                    echo "::error file=${file}::unsupported ecosystem; human review required"
                    failed=true
                    continue
                    ;;
            esac
            ;;
    esac

    changed+="${file##*/} "

    fetch "${file}" "${merge_base}" "${work}/base"
    fetch "${file}" "${HEAD_SHA}" "${work}/head"

    if ! "${here}/${script}" "${work}/base" "${work}/head" >>"${work}/bumps.jsonl"; then
        echo "::error file=${file}::not a plain version bump; human review required"
        failed=true
    fi
done <<<"${files}"

for pair in Cargo.toml:Cargo.lock mix.exs:mix.lock; do
    manifest=${pair%%:*}
    lockfile=${pair##*:}
    if [[ ${changed} == *" ${manifest} "* && ${changed} != *" ${lockfile} "* ]]; then
        echo "::error::${manifest} changed without ${lockfile}; human review required"
        failed=true
    fi
done

if [[ ${failed} == true ]]; then
    exit 1
fi

bumps=$(jq -s -c . "${work}/bumps.jsonl")
echo "bumps=${bumps}" | tee -a "${GITHUB_OUTPUT}"
