#!/usr/bin/env bash
# Print the action bumps between two workflow or action files, and fail on any
# other change.
#
# Usage: bump-sentinel-workflow.sh BASE HEAD
#   BASE  the file before the pull request.
#   HEAD  the file after it.
# Prints one JSON object per bumped action:
#   {"ecosystem": "github-actions", "name": "owner/repo", "old": "v17", "new": "v18.0.0",
#    "old_sha": "<40 hex>", "new_sha": "<40 hex>"}
# "old" and "new" come from the comment; "old_sha" and "new_sha" are the pinned
# commits, which are what runs.
# The files must have the same number of lines, and a line that differs must
# be a SHA-pinned `uses:` line (see pin-lines.sh) in both, equal except for the
# SHA and the comment, which in both must be exactly `# v<major>[.<minor>[.<patch>]]`.
# Any other difference exits 1.
set -euo pipefail

usage="usage: $0 BASE HEAD"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
base=${1:?${usage}}
head=${2:?${usage}}

here=$(dirname "$0")

mapfile -t old <"${base}"
mapfile -t new <"${head}"

if ((${#old[@]} != ${#new[@]})); then
    echo "the line count changed" >&2
    exit 1
fi

old_pins=$("${here}/pin-lines.sh" <"${base}")
new_pins=$("${here}/pin-lines.sh" <"${head}")

for i in "${!old[@]}"; do
    if [[ ${old[i]} == "${new[i]}" ]]; then
        continue
    fi

    line=$((i + 1))
    before=$(jq -c --argjson line "${line}" 'select(.kind == "pin" and .line == $line)' <<<"${old_pins}")
    after=$(jq -c --argjson line "${line}" 'select(.kind == "pin" and .line == $line)' <<<"${new_pins}")

    if [[ -z ${before} || -z ${after} ]]; then
        echo "line ${line} is not a pinned uses: line in both files" >&2
        exit 1
    fi

    jq -n -c --argjson old "${before}" --argjson new "${after}" '
      "^# (?<version>v[0-9]+(\\.[0-9]+){0,2})$" as $comment
      | def unpinned: . as $pin | .prefix | sub($pin.sha; "");

      if ($old | unpinned) != ($new | unpinned) or $old.indent != $new.indent then
        error("line \($old.line) changes more than the SHA and the version comment")
      elif ($old.comment | test($comment) | not) or ($new.comment | test($comment) | not) then
        error("line \($old.line): the comment is not # v<major>[.<minor>[.<patch>]]")
      else
        {ecosystem: "github-actions", name: $old.action,
         old: ($old.comment | capture($comment).version),
         new: ($new.comment | capture($comment).version),
         old_sha: $old.sha, new_sha: $new.sha}
      end'
done
