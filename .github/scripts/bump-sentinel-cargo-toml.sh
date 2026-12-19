#!/usr/bin/env bash
# Fail unless two Cargo.toml files differ only in dependency version
# requirements.
#
# Usage: bump-sentinel-cargo-toml.sh BASE HEAD
#   BASE  Cargo.toml before the pull request.
#   HEAD  Cargo.toml after it.
# Prints nothing: the resolved versions are in Cargo.lock. In the
# [dependencies], [dev-dependencies] and [build-dependencies] tables, at any
# depth (workspace and target tables included), a requirement string, or the
# "version" key of a dependency table, is blanked in both files before they
# are compared. Any other difference, such as a new dependency, a new key or
# a changed feature list, exits 1.
set -euo pipefail

usage="usage: $0 BASE HEAD"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
base=${1:?${usage}}
head=${2:?${usage}}

here=$(dirname "$0")
work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

"${here}/bump-sentinel-toml.sh" <"${base}" >"${work}/base.json"
"${here}/bump-sentinel-toml.sh" <"${head}" >"${work}/head.json"

jq -n -e \
    --slurpfile base "${work}/base.json" --slurpfile head "${work}/head.json" '
  def blank:
    if type == "string" then ""
    elif type == "object" and has("version") then .version = ""
    else . end;

  def normalize:
    walk(
      if type == "object" then
        with_entries(
          if (.key | IN("dependencies", "dev-dependencies", "build-dependencies")) and (.value | type == "object")
          then .value |= map_values(blank)
          else . end)
      else . end);

  ($base[0] | normalize) == ($head[0] | normalize)' >/dev/null
