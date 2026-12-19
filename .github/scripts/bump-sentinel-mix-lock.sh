#!/usr/bin/env bash
# Print the version bumps between two mix.lock files, and fail on any other
# change.
#
# Usage: bump-sentinel-mix-lock.sh BASE HEAD
#   BASE  mix.lock before the pull request.
#   HEAD  mix.lock after it.
# Prints one JSON object per bumped package:
#   {"ecosystem": "hex", "name": "...", "old": "1.2.3", "new": "1.2.4"}
# mix.lock is an Elixir term, which no standard tool reads. Every line between
# "%{" and "}" must have the shape of a Hex package from the hexpm repository,
#   "key": {:hex, :package, "version", "hash", [build tools], [deps], "hexpm", "hash"},
# and a line of any other shape (a git or path dependency, another repository)
# exits 1. A key added or removed, or a package whose checksums change without
# a new version, exits 1 too.
set -euo pipefail

usage="usage: $0 BASE HEAD"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
base=${1:?${usage}}
head=${2:?${usage}}

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

parse() {
    jq -R -n -c '
      "^  \"(?<key>[^\"]+)\": \\{:hex, :(?<package>[a-z0-9_]+), \"(?<version>[^\"]+)\", \"(?<hash>[0-9a-f]+)\", \\[[^\\]]*\\], \\[.*\\], \"hexpm\", \"(?<outer>[0-9a-f]+)\"\\},?$" as $line
      | [inputs
         | select(. != "%{" and . != "}")
         | if test($line) then capture($line) else error("unrecognized line: " + .) end]' <"$1"
}

parse "${base}" >"${work}/base.json"
parse "${head}" >"${work}/head.json"

jq -n -c --slurpfile base "${work}/base.json" --slurpfile head "${work}/head.json" '
  ($base[0]) as $old
  | ($head[0]) as $new
  | if ($old | map(.key) | sort) != ($new | map(.key) | sort) then
      error("a package was added or removed")
    else . end
  | $new[] as $n
  | ($old[] | select(.key == $n.key)) as $o
  | if $o.package != $n.package then
      error("\($n.key): the Hex package changed")
    elif $o.version == $n.version then
      if $o.hash != $n.hash or $o.outer != $n.outer then
        error("\($n.key): checksum changed without a new version")
      else empty end
    else
      {ecosystem: "hex", name: $n.package, old: $o.version, new: $n.version}
    end'
