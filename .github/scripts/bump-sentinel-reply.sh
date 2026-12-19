#!/usr/bin/env bash
# Check a model's reply and print it as a verdict.
#
# Usage: bump-sentinel-reply.sh < reply
# Reads the reply text on stdin. It must be a JSON object that has exactly
# "verdict" ("safe" or "needs-review") and "reasons" (strings, at least one
# for "needs-review"). Prints the object on stdout; exits 1 with nothing on
# stdout for any other text.
set -euo pipefail

jq -e '
    select(keys == ["reasons", "verdict"]
           and (.verdict == "safe" or .verdict == "needs-review")
           and (.reasons | type == "array" and all(type == "string"))
           and (.verdict == "safe" or (.reasons | length) > 0))
'
