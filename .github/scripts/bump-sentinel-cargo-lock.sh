#!/usr/bin/env bash
# Print the version bumps between two Cargo.lock files, and fail on any other
# change.
#
# Usage: bump-sentinel-cargo-lock.sh BASE HEAD
#   BASE  Cargo.lock before the pull request.
#   HEAD  Cargo.lock after it.
# Prints one JSON object per bumped crate:
#   {"ecosystem": "cargo", "name": "...", "old": "1.2.3", "new": "1.2.4"}
# Exits 1 when a package is added or removed, when more than one version of a
# crate changes, when a changed package does not come from the crates.io
# registry (a git, path or other registry source), or when a package changes
# without a new version. Only name, version, source and checksum are compared:
# the dependency list of a package changes whenever a duplicate crate it
# names is bumped.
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

jq -n -c \
    --arg registry "registry+https://github.com/rust-lang/crates.io-index" \
    --slurpfile base "${work}/base.json" --slurpfile head "${work}/head.json" '
  # A lockfile without dependencies has no package table, so absence is data.
  def packages: (.package // []) | map({name, version, source, checksum});

  ($base[0] | packages) as $old
  | ($head[0] | packages) as $new
  | ($old - $new) as $removed
  | ($new - $old) as $added
  | ($removed + $added | map(.name) | unique)[] as $name
  | [$removed[] | select(.name == $name)] as $r
  | [$added[] | select(.name == $name)] as $a
  | if ($r | length) != 1 or ($a | length) != 1 then
      error("\($name): added, removed or several versions changed")
    elif ($r[0].source != $registry) or ($a[0].source != $registry) then
      error("\($name): source is not the crates.io registry")
    elif $r[0].version == $a[0].version then
      error("\($name): changed without a new version")
    else
      {ecosystem: "cargo", name: $name, old: $r[0].version, new: $a[0].version}
    end'
