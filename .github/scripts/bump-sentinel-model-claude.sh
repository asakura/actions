#!/usr/bin/env bash
# Ask Claude Code, signed in as the person running it, for a verdict on one
# message.
#
# Usage: bump-sentinel-model-claude.sh MESSAGE_FILE
#   MESSAGE_FILE  path of the message, output of bump-sentinel-message.sh.
# Env:
#   MODEL  model id passed to claude.
# Prints the reply text on stdout, like bump-sentinel-model-api.sh: the model's
# answer as JSON, which bump-sentinel-reply.sh checks. Exits 1 with the reason
# on stderr when claude gives no answer: a login that is signed out or out of
# quota, a timeout, an error result.
# claude runs with no tools, no MCP servers, no slash commands, no settings
# files and no saved session, in an empty directory, with the system prompt
# (bump-sentinel-prompt.sh MESSAGE_FILE) in place of its own and the schema
# (.github/bump-sentinel-schema.json) as its output format. An API key in the
# environment would make claude bill the key instead of the login, so both
# variables that carry one are removed for the call. So are GH_TOKEN and
# GITHUB_TOKEN: the sweep holds a GitHub token with repo scope, and claude,
# which reads untrusted text, needs none.
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "usage: $0 MESSAGE_FILE" >&2
    exit 2
fi

: "${MODEL:?MODEL is required}"

message_file=$(realpath "$1")
here=$(realpath "$(dirname "$0")/..")
system_prompt=$("$(dirname "$0")/bump-sentinel-prompt.sh" "${message_file}")
schema=$(<"${here}/bump-sentinel-schema.json")

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT
cd "${work}"

if ! output=$(env -u ANTHROPIC_API_KEY -u ANTHROPIC_AUTH_TOKEN -u GH_TOKEN -u GITHUB_TOKEN timeout 300 \
    claude --print --model "${MODEL}" --tools "" --strict-mcp-config --disable-slash-commands \
    --setting-sources "" --no-session-persistence --output-format json \
    --system-prompt "${system_prompt}" --json-schema "${schema}" <"${message_file}"); then
    echo "claude failed: ${output}" >&2
    exit 1
fi

if ! jq -er 'select(.is_error == false) | .structured_output | tojson' <<<"${output}"; then
    detail=$(jq -r '.result' <<<"${output}" || true)
    echo "claude gave no answer: ${detail}" >&2
    exit 1
fi
