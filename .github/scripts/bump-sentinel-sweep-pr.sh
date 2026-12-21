#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Review one pull request that bump-sentinel held as pending, with Claude Code,
# and settle its verdict status.
#
# Usage: bump-sentinel-sweep-pr.sh REPOSITORY NUMBER MODEL BOTS
#   REPOSITORY  owner/name.
#   NUMBER      pull request number.
#   MODEL       model id passed to claude.
#   BOTS        JSON array of the app names of the reviewed bots, such as
#               ["dependabot","renovate"]; it must match the input trusted-bots
#               of the workflow.
# Needs gh (logged in, with repo scope), jq and a signed-in claude on PATH.
# Runs on a person's machine, not on a runner.
# Leaves the pull request alone when its status "bump-sentinel / verdict" on the
# head commit is not pending (the sweep or a run of the workflow already
# settled it). Otherwise it runs the gates of bump-sentinel.yml (the same
# scripts, in the same order), reads the
# evidence that the workflow run uploaded as the artifact bump-sentinel-evidence
# (the run that posted the pending status; the sweep does not collect it again;
# the artifact must have the digest that the status's URL carries),
# asks claude (bump-sentinel-model-claude.sh) and then:
#   safe          status success, label removed, auto-merge armed (rebase): the
#                 repository's own required checks still have to pass.
#   needs-review  status failure with the first reason, label removed, a
#                 comment with the reasons.
#   no answer, or a gate fails (it passed in the workflow, so something is
#                 wrong with this run or the pull request changed under it)
#                 exits 1 and changes nothing: the pull request is tried again
#                 on the next run.
# A pull request whose evidence artifact has expired (artifacts are kept 7
# days) is skipped with a message: a re-run of the workflow uploads it again.
# A pull request whose head moved while claude read it is left alone.
set -euo pipefail

if [[ $# -ne 4 ]]; then
    echo "usage: $0 REPOSITORY NUMBER MODEL BOTS" >&2
    exit 2
fi

repository=$1
number=$2
here=$(realpath "$(dirname "$0")")
# shellcheck source=bump-sentinel-constants.sh
source "${here}/bump-sentinel-constants.sh"

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

# The environment of the gate scripts, as the workflow gives it.
export GITHUB_REPOSITORY=${repository}
export PR_NUMBER=${number}
export RUNNER_TEMP=${work}
export GITHUB_OUTPUT=${work}/output
export MODEL=$3
TRUSTED_BOTS=$(jq -c 'map(. + "[bot]")' <<<"$4")
export TRUSTED_BOTS
GH_TOKEN=$(gh auth token)
export GH_TOKEN

pr=$(gh api "repos/${repository}/pulls/${number}")
head_sha=$(jq -r '.head.sha' <<<"${pr}")
export HEAD_SHA=${head_sha}
BASE_SHA=$(jq -r '.base.sha' <<<"${pr}")
export BASE_SHA

# `gh api -f` sends a POST unless the method is given, and this endpoint has no POST route.
status=$(gh api "repos/${repository}/commits/${head_sha}/status" --method GET -f per_page=100 \
    --jq "[.statuses[] | select(.context == \"${context}\")][0]")
state=$(jq -r '.state' <<<"${status}")
if [[ ${state} != pending ]]; then
    echo "${repository}#${number}: status is '${state}', not pending; skipped"
    exit 0
fi

: >"${GITHUB_OUTPUT}"
if ! "${here}/bump-sentinel-commits.sh" || ! "${here}/bump-sentinel-scope.sh" || ! "${here}/bump-sentinel-bumps.sh"; then
    echo "${repository}#${number}: a gate failed; left pending"
    exit 1
fi
export BUMPS
BUMPS=$(sed -n 's/^bumps=//p' "${GITHUB_OUTPUT}")
if ! "${here}/bump-sentinel-semver.sh" || ! "${here}/bump-sentinel-registry.sh"; then
    echo "${repository}#${number}: a gate failed; left pending"
    exit 1
fi

# The pending status of the workflow links to its run and ends in the digest of
# the evidence artifact: #evidence=sha256:DIGEST. The run must be a pull request
# run of this head, and the artifact the one with that digest.
target=$(jq -r '.target_url' <<<"${status}")
run_id=${target#*/runs/}
run_id=${run_id%%#*}
expected=${target##*#evidence=}
if [[ ${expected} == "${target}" ]]; then
    echo "${repository}#${number}: the status has no evidence digest; left pending"
    exit 1
fi
run=$(gh api "repos/${repository}/actions/runs/${run_id}")
run_head=$(jq -r '.head_sha' <<<"${run}")
run_event=$(jq -r '.event' <<<"${run}")
if [[ ${run_head} != "${head_sha}" || ${run_event} != pull_request ]]; then
    echo "${repository}#${number}: the run ${run_id} is not a pull request run of the head; left pending"
    exit 1
fi
artifact=bump-sentinel-evidence
found=$(gh api "repos/${repository}/actions/runs/${run_id}/artifacts" \
    --jq "limit(1; .artifacts[] | select(.name == \"${artifact}\" and .expired == false) | [.id, .digest] | @tsv)")
if [[ -z ${found} ]]; then
    echo "${repository}#${number}: the evidence of run ${run_id} has expired; re-run the workflow; skipped"
    exit 0
fi
IFS=$'\t' read -r artifact_id digest <<<"${found}"
if [[ ${digest} != "${expected}" ]]; then
    echo "${repository}#${number}: the evidence artifact has digest ${digest}, not ${expected}; left pending"
    exit 1
fi
gh api "repos/${repository}/actions/artifacts/${artifact_id}/zip" >"${work}/evidence.zip"
zip_sum=$(sha256sum "${work}/evidence.zip")
if [[ sha256:${zip_sum%% *} != "${expected}" ]]; then
    echo "${repository}#${number}: the downloaded evidence does not match its digest; left pending"
    exit 1
fi
python3 -I -m zipfile -e "${work}/evidence.zip" "${work}/evidence"
# The artifact holds exactly the pieces FILE.1 ... FILE.N (the upload step's
# path is FILE.*), so the number of files is the number of pieces.
pieces=("${work}/evidence"/*)
chunks=${#pieces[@]}
evidence_file=${pieces[0]%.*}
# The strictest verdict of the pieces: the first "needs-review" ends the loop
# with its verdict in ${work}/verdict.
for ((part = 1; part <= chunks; part++)); do
    "${here}/bump-sentinel-message.sh" "${evidence_file}.${part}" "${part}" "${chunks}" >"${work}/message"
    if ! reply=$("${here}/bump-sentinel-model-claude.sh" "${work}/message") ||
        ! "${here}/bump-sentinel-reply.sh" <<<"${reply}" >"${work}/verdict"; then
        echo "${repository}#${number}: no answer from claude for part ${part} of ${chunks}; left pending"
        exit 1
    fi
    if ! jq -e '.verdict == "safe"' "${work}/verdict" >/dev/null; then
        break
    fi
done

if jq -e '.verdict == "safe"' "${work}/verdict" >/dev/null; then
    state=success
    description='The sweep reviewed the changed code with claude: safe'
else
    state=failure
    description=$(jq -r --arg gate "${sweep_gate}" '$gate + ": " + .reasons[0] | .[0:140]' "${work}/verdict")
fi

current_sha=$(gh api "repos/${repository}/pulls/${number}" --jq '.head.sha')
if [[ ${current_sha} != "${head_sha}" ]]; then
    echo "${repository}#${number}: the head moved to ${current_sha}; left alone"
    exit 0
fi

# A veto of the model: its reasons come from a model that read untrusted text,
# so they go in a code block, with backticks removed.
if [[ ${state} == failure ]]; then
    {
        echo '### bump-sentinel: human review required'
        echo
        echo "The sweep asked claude about the changed code of ${head_sha}, and it found something that needs a person to look at it:"
        echo
        echo '```text'
        jq -r '.reasons[] | "- " + gsub("`"; "")' "${work}/verdict"
        echo '```'
    } | gh pr comment "${number}" --repo "${repository}" --body-file -
fi

gh api --method POST "repos/${repository}/statuses/${head_sha}" \
    -f state="${state}" -f context="${context}" -f description="${description}" >/dev/null
gh pr edit "${number}" --repo "${repository}" --remove-label "${label}"
if [[ ${state} == success ]]; then
    gh pr merge "${number}" --repo "${repository}" --auto --rebase
fi
echo "${repository}#${number}: ${state}"
