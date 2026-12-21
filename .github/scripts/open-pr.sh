#!/usr/bin/env bash
# Commit some files on a branch through the API and open or update the pull request for it.
#
# Usage: open-pr.sh
# Env:
#   GH_TOKEN        token of a GitHub App with contents: write and pull-requests: write.
#                   It must not be the job's GITHUB_TOKEN: a pull request opened with that
#                   one has its workflow runs held for approval.
#   BRANCH          branch that holds the commit and is the head of the pull request; the
#                   workflow owns it, and so owns the branch ${BRANCH}-tmp.
#   BASE            branch the pull request targets.
#   TITLE           pull request title.
#   BODY            pull request body.
#   COMMIT_MESSAGE  commit message.
#   FILES           JSON array of the paths to commit.
#   LABELS          JSON array of labels; each must already exist.
# Runner: GITHUB_REPOSITORY.
# Runs in the checkout of the repository, with the changes in the working tree. It
# commits only FILES: the working tree also holds the checkout of this repository
# that the workflow runs the script from. The commit is created with the
# createCommitOnBranch mutation on the temporary branch ${BRANCH}-tmp, which points at
# the checked-out commit: GitHub signs a commit created that way by an App, and the App
# is its author. BRANCH is then moved to the new commit in one step, so the head of an
# open pull request goes from the old commit to the new one and the pull request is
# never left without a diff. The caller runs it only when FILES changed, and owns
# concurrency: two runs share the temporary branch.
set -euo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"
: "${BRANCH:?BRANCH is required}"
: "${BASE:?BASE is required}"
: "${TITLE:?TITLE is required}"
: "${BODY:?BODY is required}"
: "${COMMIT_MESSAGE:?COMMIT_MESSAGE is required}"
: "${FILES:?FILES is required}"
: "${LABELS:?LABELS is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

file_lines=$(jq -r '.[]' <<<"${FILES}")
label_lines=$(jq -r '.[]' <<<"${LABELS}")
mapfile -t files <<<"${file_lines}"
mapfile -t labels <<<"${label_lines}"
create_labels=()
edit_labels=()
for label in "${labels[@]}"; do
    create_labels+=(--label "${label}")
    edit_labels+=(--add-label "${label}")
done

base=$(git rev-parse HEAD)

# Point the branch $1 at the commit $2: move it when it exists, else create it.
# matching-refs matches by prefix, so select the exact ref.
point_branch() {
    local exists
    exists=$(gh api "repos/${GITHUB_REPOSITORY}/git/matching-refs/heads/$1" \
        --jq '[.[] | select(.ref == "refs/heads/'"$1"'")] | length')
    if [[ ${exists} -gt 0 ]]; then
        gh api --method PATCH "repos/${GITHUB_REPOSITORY}/git/refs/heads/$1" \
            --field sha="$2" --field force=true >/dev/null
    else
        gh api --method POST "repos/${GITHUB_REPOSITORY}/git/refs" \
            --field ref="refs/heads/$1" --field sha="$2" >/dev/null
    fi
}

# A temporary branch left over from a run that failed before deleting it still exists;
# point_branch moves it back to base.
tmp_branch="${BRANCH}-tmp"
point_branch "${tmp_branch}" "${base}"

# The contents travel through pipes: a file's base64 text can exceed the limit on one
# argument (128 KiB on Linux), which jq --arg would hit.
oid=$(
    for file in "${files[@]}"; do
        base64 --wrap=0 -- "${file}" | jq -R --arg path "${file}" '{path: $path, contents: .}'
    done | jq -s --arg repository "${GITHUB_REPOSITORY}" --arg branch "${tmp_branch}" \
        --arg message "${COMMIT_MESSAGE}" --arg base "${base}" '{
    query: "mutation($input: CreateCommitOnBranchInput!) { createCommitOnBranch(input: $input) { commit { oid } } }",
    variables: {input: {
        branch: {repositoryNameWithOwner: $repository, branchName: $branch},
        message: {headline: $message},
        expectedHeadOid: $base,
        fileChanges: {additions: .}
    }}
}' | gh api graphql --input - --jq '.data.createCommitOnBranch.commit.oid'
)

point_branch "${BRANCH}" "${oid}"
gh api --method DELETE "repos/${GITHUB_REPOSITORY}/git/refs/heads/${tmp_branch}"

number=$(gh pr list --repo "${GITHUB_REPOSITORY}" --head "${BRANCH}" --base "${BASE}" --state open \
    --json number --jq '.[].number')
if [[ -n ${number} ]]; then
    gh pr edit "${number}" --repo "${GITHUB_REPOSITORY}" --title "${TITLE}" --body "${BODY}" \
        "${edit_labels[@]}"
    echo "updated pull request ${number}"
else
    gh pr create --repo "${GITHUB_REPOSITORY}" --head "${BRANCH}" --base "${BASE}" \
        --title "${TITLE}" --body "${BODY}" "${create_labels[@]}"
fi
