#!/usr/bin/env bash
# Ask the Messages API for a verdict on one message.
#
# Usage: bump-sentinel-model-api.sh MESSAGE_FILE
#   MESSAGE_FILE  path of the message, output of bump-sentinel-message.sh.
# Env:
#   MODEL  model id sent to the Messages API.
#   ANTHROPIC_API_KEY  API key; sent in the x-api-key header, never on a command line.
#                      Must not be empty.
# Runner: RUNNER_TEMP.
# Prints the model's reply text on stdout: the model's answer as written,
# which bump-sentinel-reply.sh checks. Sends the system prompt
# (bump-sentinel-prompt.sh MESSAGE_FILE) and the message in one request to POST /v1/messages. The request has no tools: the
# model reads text and answers with JSON, nothing else. Structured outputs
# (output_config.format, schema .github/bump-sentinel-schema.json) make the
# reply follow the schema; the reply is checked again, because the schema is a
# request, not a check. A request is tried up to three times within 200 s,
# each try for at most 150 s. Exits 1 with the reason on stderr when there is
# no reply text: an HTTP error, or a response that did not end normally (stop
# reason other than end_turn).
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: $0 MESSAGE_FILE" >&2
    exit 2
fi

: "${MODEL:?MODEL is required}"
: "${ANTHROPIC_API_KEY:?ANTHROPIC_API_KEY is required}"
: "${RUNNER_TEMP:?RUNNER_TEMP is required}"

message_file=$1
here=$(dirname "$0")
request="${RUNNER_TEMP}/bump-sentinel-request.json"
response="${RUNNER_TEMP}/bump-sentinel-response.json"

system=$("${here}/bump-sentinel-prompt.sh" "${message_file}")

jq -n \
    --arg model "${MODEL}" \
    --arg system "${system}" \
    --rawfile message "${message_file}" \
    --slurpfile schema "${here}/../bump-sentinel-schema.json" \
    '{
        model: $model,
        max_tokens: 16000,
        system: $system,
        messages: [{role: "user", content: $message}],
        output_config: {format: {type: "json_schema", schema: $schema[0]}}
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
    echo "the Messages API request failed: ${detail}" >&2
    exit 1
fi

if ! jq -er 'select(.stop_reason == "end_turn") | [.content[] | select(.type == "text") | .text] | join("")' "${response}"; then
    stop_reason=$(jq -r '.stop_reason' "${response}")
    echo "the model did not finish its answer (stop reason: ${stop_reason})" >&2
    exit 1
fi
