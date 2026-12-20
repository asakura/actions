#!/usr/bin/env bash
# shellcheck source-path=SCRIPTDIR
# Ask a model whether the changed code of a dependency update is safe to merge.
#
# Usage: bump-sentinel-verdict.sh
# Env:
#   EVIDENCE_FILE  path of the evidence, output "file" of bump-sentinel-evidence.sh.
#   CHUNKS  the number of pieces, output "chunks" of bump-sentinel-evidence.sh.
#   MODEL  model id sent to the Messages API.
#   ANTHROPIC_API_KEY  API key; sent in the x-api-key header, never on a command line.
#                      May be empty: the secret is optional.
# Runner: RUNNER_TEMP, GITHUB_STEP_SUMMARY, GITHUB_OUTPUT, GITHUB_SERVER_URL,
#   GITHUB_REPOSITORY, GITHUB_RUN_ID.
# Outputs: unreviewed=true and report=PATH, only when the model could not
#   answer (below).
# For each piece of the evidence ("file".N), builds the message
# (bump-sentinel-message.sh), asks the Messages API (bump-sentinel-model-api.sh)
# and checks the reply (bump-sentinel-reply.sh). The verdict is the strictest
# of the pieces: the first "needs-review" ends the loop. Each piece is judged
# in its own call, which sees the headings and files of the other pieces but
# not their code. "needs-review" exits 1, writes the reasons to the job
# summary and the veto report (bump-sentinel-veto.sh). "safe" exits 0 and
# writes nothing. When the model could not answer (no key, a failed
# call or an answer that is not a valid verdict) the script writes the report a
# person reads, the reason and the evidence, to RUNNER_TEMP, outputs
# unreviewed=true and its path, and exits 0: that is an expected state, not a
# failure of the job, and the status job holds the pull request as pending. A
# "needs-review" is an answer: it sets neither output. The call takes at most
# 200 s per try (see the model script), so the step ends well inside the job's
# timeout.
set -euo pipefail

: "${EVIDENCE_FILE:?EVIDENCE_FILE is required}"
: "${CHUNKS:?CHUNKS is required}"
: "${MODEL:?MODEL is required}"
: "${ANTHROPIC_API_KEY?ANTHROPIC_API_KEY is required}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
: "${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
: "${GITHUB_SERVER_URL:?GITHUB_SERVER_URL is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_RUN_ID:?GITHUB_RUN_ID is required}"

here=$(dirname "$0")
verdict="${RUNNER_TEMP}/bump-sentinel-verdict.json"
report="${RUNNER_TEMP}/bump-sentinel-report.md"

# The model could not answer. Write the report for a person, the reason
# ($1) and the evidence, and end the step. Both come from outside (an API error
# message, a diff of a dependency), so they go in code blocks with backticks
# removed, which keeps them from becoming markup or pinging anyone.
not_reviewed() {
    local reason=$1
    {
        echo '### bump-sentinel: not reviewed by the model'
        echo
        echo 'The model could not answer, so a person has to review this pull request. Reason:'
        echo
        echo '```text'
        printf '%s\n' "${reason}" | tr -d '`'
        echo '```'
        echo
        echo "The changed code of the bumps, with backticks removed. The run's artifact bump-sentinel-unreviewed has the same text: ${GITHUB_SERVER_URL}/${GITHUB_REPOSITORY}/actions/runs/${GITHUB_RUN_ID}"
        echo
        echo '```diff'
        tr -d '`' <"${EVIDENCE_FILE}"
        echo '```'
    } >"${report}"
    echo "unreviewed=true" | tee -a "${GITHUB_OUTPUT}"
    echo "report=${report}" | tee -a "${GITHUB_OUTPUT}"
    echo "::warning::${reason}; human review required"
    exit 0
}

# An empty value is the case here: the secret is optional, and a Dependabot
# pull request reads the Dependabot secrets, where it may not be set.
if [[ -z ${ANTHROPIC_API_KEY} ]]; then
    not_reviewed "no Anthropic API key was passed (not set as a secret, or a Dependabot pull request without a Dependabot secret)"
fi

message="${RUNNER_TEMP}/bump-sentinel-message.txt"
model_error="${RUNNER_TEMP}/bump-sentinel-model-error.txt"
for ((part = 1; part <= CHUNKS; part++)); do
    "${here}/bump-sentinel-message.sh" "${EVIDENCE_FILE}.${part}" "${part}" "${CHUNKS}" >"${message}"

    if ! reply=$("${here}/bump-sentinel-model-api.sh" "${message}" 2>"${model_error}"); then
        not_reviewed "part ${part} of ${CHUNKS}: $(<"${model_error}")"
    fi

    if ! "${here}/bump-sentinel-reply.sh" <<<"${reply}" >"${verdict}"; then
        not_reviewed "part ${part} of ${CHUNKS}: the model's answer is not a valid verdict"
    fi

    if ! jq -e '.verdict == "safe"' "${verdict}" >/dev/null; then
        break
    fi
done

if jq -e '.verdict == "safe"' "${verdict}" >/dev/null; then
    exit 0
fi

# The reasons come from a model that read untrusted text: they go in a code
# block, with backticks removed, so they cannot become markup.
{
    echo '### bump-sentinel: human review required'
    echo
    echo 'The model found something in the changed code that needs a person to look at it:'
    echo
    echo '```text'
    jq -r '.reasons[] | "- " + .' "${verdict}" | tr -d '`'
    echo '```'
} >>"${GITHUB_STEP_SUMMARY}"
reasons="${RUNNER_TEMP}/bump-sentinel-reasons.txt"
jq -r '.reasons[]' "${verdict}" >"${reasons}"
# shellcheck source=bump-sentinel-constants.sh
source "${here}/bump-sentinel-constants.sh"
"${here}/bump-sentinel-veto.sh" "${model_gate}" "${reasons}"
echo "::error::the model asks for human review; the reasons are in the job summary"
exit 1
