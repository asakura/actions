#!/usr/bin/env bash
# Fail unless every commit of a pull request is verified and has an author the
# repository trusts: a dependency bot, or a person with push access.
#
# Usage: bump-sentinel-commits.sh
# Env:
#   PR_NUMBER  pull request number.
#   GH_TOKEN   token with pull-requests: read.
# Runner: GITHUB_REPOSITORY.
#
# Gate 0 trusts the author of the pull request, but anyone who can push to the
# branch of a bot's pull request can add commits to it. Each commit must have a
# signature that GitHub verifies (Renovate and Dependabot commits do, and
# commits of this repository's workflows, made through the API with its
# token, do) and an author that is renovate[bot], dependabot[bot],
# github-actions[bot] or a user with push access to the repository (the
# collaborators API, which counts team members too). The commits come from the
# pull requests API, so no checkout of the pull request is needed.
set -euo pipefail

: "${PR_NUMBER:?PR_NUMBER is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

# author is null when the commit's email belongs to no GitHub account, so the
# author's absence is data, not an error.
commits=$(gh api --paginate "repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}/commits" \
    --jq '.[] | [.sha[0:12], (.author.login // "no account"), .commit.verification.verified] | @tsv')

failed=false
declare -A pusher

while IFS=$'\t' read -r sha login verified; do
    if [[ ${verified} != true ]]; then
        echo "::error::commit ${sha} by ${login} has no signature that GitHub verifies"
        failed=true
        continue
    fi
    case "${login}" in
        renovate\[bot\] | dependabot\[bot\] | github-actions\[bot\]) continue ;;
        "no account")
            echo "::error::commit ${sha} has an author that is no GitHub account"
            failed=true
            continue
            ;;
        *) ;;
    esac
    if [[ -z ${pusher[${login}]+set} ]]; then
        pusher[${login}]=$(gh api "repos/${GITHUB_REPOSITORY}/collaborators/${login}/permission" --jq '.user.permissions.push')
    fi
    if [[ ${pusher[${login}]} != true ]]; then
        echo "::error::commit ${sha} is by ${login}, who has no push access to ${GITHUB_REPOSITORY}"
        failed=true
    fi
done <<<"${commits}"

if [[ ${failed} == true ]]; then
    exit 1
fi
