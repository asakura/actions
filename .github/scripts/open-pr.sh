#!/usr/bin/env bash
# Commit some files on a branch and open or update the pull request for it.
#
# Usage: open-pr.sh
# Env:
#   GH_TOKEN        token of a GitHub App with contents: write and pull-requests: write.
#                   It must not be the job's GITHUB_TOKEN: a pull request opened with that
#                   one has its workflow runs held for approval.
#   APP_SLUG        slug of that App; the commit is authored by `<slug>[bot]`.
#   BRANCH          branch to force-push; the workflow owns it.
#   BASE            branch the pull request targets.
#   TITLE           pull request title.
#   BODY            pull request body.
#   COMMIT_MESSAGE  commit message.
#   FILES           JSON array of the paths to commit.
#   LABELS          JSON array of labels; each must already exist.
# Runner: GITHUB_REPOSITORY.
# Runs in the checkout of the repository, with the changes in the working tree. It
# commits only FILES: the working tree also holds the checkout of this repository
# that the workflow runs the script from. The push authenticates with an
# http.extraheader because the checkout keeps no credentials. The caller runs it only
# when FILES changed, and owns concurrency: a second run force-pushes over the first.
set -euo pipefail

: "${GH_TOKEN:?GH_TOKEN is required}"
: "${APP_SLUG:?APP_SLUG is required}"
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

# The numeric id of the bot user is part of the noreply address that GitHub attributes
# a commit to.
bot_id=$(gh api "users/${APP_SLUG}[bot]" --jq .id)

git switch --force-create "${BRANCH}"
git add -- "${files[@]}"
git -c "user.name=${APP_SLUG}[bot]" -c "user.email=${bot_id}+${APP_SLUG}[bot]@users.noreply.github.com" \
    commit --message "${COMMIT_MESSAGE}"

auth=$(printf 'x-access-token:%s' "${GH_TOKEN}" | base64 --wrap=0)
echo "::add-mask::${auth}"
git -c "http.https://github.com/.extraheader=AUTHORIZATION: basic ${auth}" \
    push --force origin "HEAD:refs/heads/${BRANCH}"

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
