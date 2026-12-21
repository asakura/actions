#!/usr/bin/env bash
# Fail unless every commit of a pull request is verified and has an author the
# repository trusts: a dependency bot, or a person with push access.
#
# Usage: bump-sentinel-commits.sh
# Env:
#   PR_NUMBER  pull request number.
#   GH_TOKEN   token with pull-requests: read.
#   TRUSTED_BOTS  JSON array of the logins of the bots whose commits pass
#              without a collaborator check, as ["dependabot[bot]"].
# Runner: GITHUB_REPOSITORY.
#
# Gate 0 trusts the author of the pull request, but anyone who can push to the
# branch of a bot's pull request can add commits to it. Each commit therefore
# needs a signature that GitHub verifies and an author that is github-actions[bot],
# a login of TRUSTED_BOTS or a user with push access to the repository (the
# collaborators API, which counts team members too). Renovate and Dependabot
# commits are signed by GitHub, and so are the commits that this repository's
# workflows make through the API with its token. The commits come
# from the pull requests API, so no checkout of the pull request is needed.
#
# The author is a field the pusher writes, and the signature is checked against
# the committer. A commit that names a bot as author must therefore also have
# web-flow as committer: GitHub commits and signs for Renovate and Dependabot,
# while a person who signs with their own key is the committer. The gate does
# not stop a person with push access who commits as themselves: their commit
# passes as a collaborator's. A login of TRUSTED_BOTS passes on the signature
# and web-flow alone, so whoever sets the list decides which authors skip the
# collaborator check.
set -euo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"
: "${PR_NUMBER:?PR_NUMBER is required}"
: "${TRUSTED_BOTS:?TRUSTED_BOTS is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

# author and committer are null when the commit's email belongs to no GitHub
# account, so their absence is data, not an error.
commits=$(gh api --paginate "repos/${GITHUB_REPOSITORY}/pulls/${PR_NUMBER}/commits" \
    --jq '.[] | [.sha[0:12], (.author.login // "no account"), (.committer.login // "no account"), .commit.verification.verified] | @tsv')

bots=$(jq -r '. + ["github-actions[bot]"] | .[]' <<<"${TRUSTED_BOTS}")

failed=false
declare -A pusher

while IFS=$'\t' read -r sha login committer verified; do
    if [[ ${verified} != true ]]; then
        echo "::error::commit ${sha} by ${login} has no signature that GitHub verifies"
        failed=true
        continue
    fi
    if [[ ${login} == "no account" ]]; then
        echo "::error::commit ${sha} has an author that is no GitHub account"
        failed=true
        continue
    fi
    if grep -Fxq -- "${login}" <<<"${bots}"; then
        if [[ ${committer} != web-flow ]]; then
            echo "::error::commit ${sha} names ${login} as author but is committed by ${committer}, not web-flow"
            failed=true
        fi
        continue
    fi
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
