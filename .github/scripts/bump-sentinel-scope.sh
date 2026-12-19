#!/usr/bin/env bash
# Fail unless a pull request changes only dependency manifests, lockfiles and
# workflow or action files: a dependency bump touches nothing else.
#
# Usage: bump-sentinel-scope.sh
# Env:
#   PR_NUMBER  pull request number.
#   GH_TOKEN   token with pull-requests: read.
# Runner: GITHUB_REPOSITORY.
#
# The file list comes from the pull requests API, so no checkout of the pull
# request is needed. Both the new and the previous name of a renamed file are
# checked. This decides only which files may change; what changes inside a
# manifest or lockfile is checked by later steps.
set -euo pipefail

: "${PR_NUMBER:?PR_NUMBER is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

# The API includes previous_filename only for renamed files, so its absence is
# normal and prints nothing.
files=$(gh api --paginate "repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}/files" \
    --jq '.[] | .filename, (.previous_filename // empty)')

failed=false

while IFS= read -r file; do
    case "${file##*/}" in
        Cargo.toml | Cargo.lock | package.json | package-lock.json | npm-shrinkwrap.json | yarn.lock | pnpm-lock.yaml | \
            requirements*.txt | pyproject.toml | poetry.lock | uv.lock | go.mod | go.sum | mix.exs | mix.lock | flake.nix | flake.lock)
            continue
            ;;
        *) ;;
    esac

    case "${file}" in
        .github/workflows/*.yml | .github/workflows/*.yaml | .github/actions/*/action.yml | .github/actions/*/action.yaml)
            continue
            ;;
        *)
            echo "::error file=${file}::not a manifest, lockfile or workflow file; human review required"
            failed=true
            ;;
    esac
done <<<"${files}"

if [[ ${failed} == true ]]; then
    exit 1
fi
