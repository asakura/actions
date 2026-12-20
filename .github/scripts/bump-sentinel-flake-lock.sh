#!/usr/bin/env bash
# Print the input bumps between two flake.lock files, and fail on any other
# change.
#
# Usage: bump-sentinel-flake-lock.sh BASE HEAD
#   BASE  flake.lock before the pull request.
#   HEAD  flake.lock after it.
# Prints one JSON object per input whose locked revision changed:
#   {"ecosystem": "nix", "name": "owner/repo", "old": "<rev>", "new": "<rev>"}
# Once the "rev", "narHash" and "lastModified" of every locked input are left
# out, the two files must be equal: no input added or removed, no other field
# changed. A changed input must be of type "github" and have no "host": the
# name is owner/repo on github.com, which is where its code is fetched from and
# what makes NixOS/nixpkgs the official repository. Anything else exits 1.
set -euo pipefail

usage="usage: $0 BASE HEAD"
if [[ $# -ne 2 ]]; then
    echo "${usage}" >&2
    exit 2
fi
base=${1:?${usage}}
head=${2:?${usage}}

jq -n -c --slurpfile base "${base}" --slurpfile head "${head}" '
  def normalize:
    .nodes |= map_values(if .locked then .locked |= del(.rev, .narHash, .lastModified) else . end);

  if ($base[0] | normalize) != ($head[0] | normalize) then
    error("flake.lock changes more than locked revisions")
  else . end
  | $base[0].nodes as $old
  | $head[0].nodes | to_entries[]
  | select(.value.locked and .value.locked.rev != $old[.key].locked.rev)
  | if .value.locked.type != "github" then
      error("\(.key): locked type is not github")
    elif .value.locked | has("host") then
      error("\(.key): locked host \(.value.locked.host) is not github.com")
    else
      {ecosystem: "nix", name: "\(.value.locked.owner)/\(.value.locked.repo)",
       old: $old[.key].locked.rev, new: .value.locked.rev}
    end'
