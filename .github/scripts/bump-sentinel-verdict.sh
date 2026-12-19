#!/usr/bin/env bash
# Ask a model whether the changed code of a dependency update is safe to merge.
#
# Usage: bump-sentinel-verdict.sh
# Env:
#   EVIDENCE_FILE  path of the evidence, output "file" of bump-sentinel-evidence.sh.
#   MODEL  model id sent to the Messages API.
#   ANTHROPIC_API_KEY  API key; sent in the x-api-key header, never on a command line.
#                      May be empty: the secret is optional.
# Runner: RUNNER_TEMP, GITHUB_STEP_SUMMARY, GITHUB_OUTPUT, GITHUB_SERVER_URL,
#   GITHUB_REPOSITORY, GITHUB_RUN_ID.
# Outputs: unreviewed=true and report=PATH, only when the model could not
#   answer (below).
# Sends the system prompt (.github/bump-sentinel-prompt.txt, one level above this script)
# and the evidence in one request to POST /v1/messages. The request has no
# tools: the model reads text and answers with JSON, nothing else. The
# evidence sits between two lines that carry a random token, so text inside it
# cannot close the block. The reply must be a JSON object that has exactly
# "verdict" ("safe" or "needs-review") and "reasons", and the response must
# have ended normally (stop_reason end_turn). Anything else, an HTTP error
# included, exits 1. "needs-review" exits 1 and writes the reasons to the job
# summary. "safe" exits 0 and writes nothing. When the model could not answer
# (no key, an HTTP error or an answer that is not a valid verdict) the script
# also writes the report a person reads, the reason and the evidence, to
# RUNNER_TEMP and outputs unreviewed=true and its path; a "needs-review" is an
# answer and sets neither. A request is tried up to three
# times within 200 s, each try for at most 150 s, so the step ends well inside
# the job's timeout.
set -euo pipefail

: "${EVIDENCE_FILE:?EVIDENCE_FILE is required}"
: "${MODEL:?MODEL is required}"
: "${ANTHROPIC_API_KEY?ANTHROPIC_API_KEY is required}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"
: "${GITHUB_STEP_SUMMARY:?GITHUB_STEP_SUMMARY is required}"
: "${GITHUB_OUTPUT:?GITHUB_OUTPUT is required}"
: "${GITHUB_SERVER_URL:?GITHUB_SERVER_URL is required}"
: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"
: "${GITHUB_RUN_ID:?GITHUB_RUN_ID is required}"

here=$(dirname "$0")
prompt="${here}/../bump-sentinel-prompt.txt"
request="${RUNNER_TEMP}/bump-sentinel-request.json"
response="${RUNNER_TEMP}/bump-sentinel-response.json"
verdict="${RUNNER_TEMP}/bump-sentinel-verdict.json"
report="${RUNNER_TEMP}/bump-sentinel-report.md"

# The model could not answer. Write the report for a person, the reason
# ($1) and the evidence, and fail the job. Both come from outside (an API error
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
    echo "::error::${reason}; human review required"
    exit 1
}

# An empty value is the case here: the secret is optional, and a Dependabot
# pull request reads the Dependabot secrets, where it may not be set.
if [[ -z ${ANTHROPIC_API_KEY} ]]; then
    not_reviewed "no Anthropic API key was passed (not set as a secret, or a Dependabot pull request without a Dependabot secret)"
fi

token=$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')

# Structured outputs (output_config.format) make the reply follow the schema.
# The reply is validated again below: the schema is a request, not a check.
jq -n \
    --arg model "${MODEL}" \
    --arg token "${token}" \
    --rawfile system "${prompt}" \
    --rawfile evidence "${EVIDENCE_FILE}" \
    '{
        model: $model,
        max_tokens: 16000,
        system: $system,
        messages: [{
            role: "user",
            content: ("Review the evidence between the line BEGIN-EVIDENCE-\($token) and the line END-EVIDENCE-\($token).\n\nBEGIN-EVIDENCE-\($token)\n\($evidence)\nEND-EVIDENCE-\($token)\n")
        }],
        output_config: {
            format: {
                type: "json_schema",
                schema: {
                    type: "object",
                    properties: {
                        verdict: {type: "string", enum: ["safe", "needs-review"]},
                        reasons: {type: "array", items: {type: "string"}}
                    },
                    required: ["verdict", "reasons"],
                    additionalProperties: false
                }
            }
        }
    }' >"${request}"

if ! printf 'header = "x-api-key: %s"\n' "${ANTHROPIC_API_KEY}" |
    curl --silent --show-error --fail-with-body --max-time 150 --retry 2 --retry-max-time 200 \
        --config - \
        --header 'anthropic-version: 2026-10-21' \
        --header 'content-type: application/json' \
        --data "@${request}" \
        --output "${response}" \
        https://api.anthropic.com/v1/messages; then
    # curl can fail before it writes a body (connect error, timeout): then the
    # file is empty and jq has nothing to print.
    detail=$(jq -r '.error.message' "${response}" || true)
    not_reviewed "the Messages API request failed: ${detail}"
fi

if ! jq -e '
    select(.stop_reason == "end_turn")
    | [.content[] | select(.type == "text") | .text] | join("")
    | fromjson
    | select(keys == ["reasons", "verdict"]
             and (.verdict == "safe" or .verdict == "needs-review")
             and (.reasons | type == "array" and all(type == "string"))
             and (.verdict == "safe" or (.reasons | length) > 0))
' "${response}" >"${verdict}"; then
    stop_reason=$(jq -r '.stop_reason' "${response}")
    not_reviewed "the model's answer is not a valid verdict (stop reason: ${stop_reason})"
fi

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
echo "::error::the model asks for human review; the reasons are in the job summary"
exit 1
