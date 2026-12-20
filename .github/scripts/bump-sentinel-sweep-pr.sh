#!/usr/bin/env bash
# Review one pull request that bump-sentinel held as pending, with Claude Code,
# and settle its verdict status.
#
# Usage: bump-sentinel-sweep-pr.sh REPOSITORY NUMBER MODEL
#   REPOSITORY  owner/name.
#   NUMBER      pull request number.
#   MODEL       model id passed to claude.
# Needs gh (logged in, with repo scope), jq and a signed-in claude on PATH.
# Runs on a person's machine, not on a runner.
# Leaves the pull request alone when its status "bump-sentinel / verdict" on the
# head commit is not pending (the sweep or a run of the workflow already
# settled it). Otherwise it runs the gates and the evidence of bump-sentinel.yml
# (the same scripts, in the same order; MAX_EVIDENCE_BYTES, MAX_TOTAL_EVIDENCE_BYTES, MAX_UNIT_BYTES and the status
# context must match it), asks claude (bump-sentinel-model-claude.sh) and then:
#   safe          status success, label removed, auto-merge armed (rebase): the
#                 repository's own required checks still have to pass.
#   needs-review  status failure with the first reason, label removed, a
#                 comment with the reasons.
#   no answer, or a gate fails (it passed in the workflow, so something is
#                 wrong with this run or the pull request changed under it)
#                 exits 1 and changes nothing: the pull request is tried again
#                 on the next run.
# A pull request whose head moved while claude read it is left alone.
set -euo pipefail

if [[ $# -ne 3 ]]; then
    echo "usage: $0 REPOSITORY NUMBER MODEL" >&2
    exit 2
fi

repository=$1
number=$2
here=$(realpath "$(dirname "$0")")
context='bump-sentinel / verdict'
label='bump-sentinel:unreviewed'

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

# The environment of the gate and evidence scripts, as the workflow gives it.
export GITHUB_REPOSITORY=${repository}
export PR_NUMBER=${number}
export RUNNER_TEMP=${work}
export GITHUB_OUTPUT=${work}/output
export MAX_EVIDENCE_BYTES=250000
export MAX_TOTAL_EVIDENCE_BYTES=1000000
export MAX_UNIT_BYTES=60000
export MODEL=$3
GH_TOKEN=$(gh auth token)
export GH_TOKEN

pr=$(gh api "repos/${repository}/pulls/${number}")
head_sha=$(jq -r '.head.sha' <<<"${pr}")
export HEAD_SHA=${head_sha}
BASE_SHA=$(jq -r '.base.sha' <<<"${pr}")
export BASE_SHA

state=$(gh api "repos/${repository}/commits/${head_sha}/status" \
    --jq "[.statuses[] | select(.context == \"${context}\")][0].state")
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
if ! "${here}/bump-sentinel-semver.sh" || ! "${here}/bump-sentinel-registry.sh" ||
    ! "${here}/bump-sentinel-evidence.sh"; then
    echo "${repository}#${number}: a gate failed; left pending"
    exit 1
fi

has_diff=$(sed -n 's/^diff=//p' "${GITHUB_OUTPUT}")
if [[ ${has_diff} != true ]]; then
    echo "${repository}#${number}: nothing was diffed, so nothing to review; skipped"
    exit 0
fi

evidence_file=$(sed -n 's/^file=//p' "${GITHUB_OUTPUT}")
chunks=$(sed -n 's/^chunks=//p' "${GITHUB_OUTPUT}")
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
    description=$(jq -r '"The sweep: " + .reasons[0] | .[0:140]' "${work}/verdict")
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
