#!/usr/bin/env bash
# Check that the setup-nix action installed Nix as it is meant to: community
# Nix, no settings the action did not write, and pipe operators enabled.
#
# Usage: check-setup-nix.sh
# Runs every check, prints an error annotation for each one that fails and
# exits 1 if any failed. Takes no input; it reads the installed Nix.
set -euo pipefail

status=0

version=$(nix --version)
echo "${version}"
if [[ ${version} == *Determinate* ]]; then
    echo "::error::Determinate Nix was installed"
    status=1
fi

# Not printed: it contains access-tokens.
config=$(nix config show)
if [[ -e /etc/nix/nix.custom.conf ]] || grep -qiE 'flakehub|determinate' <<<"${config}"; then
    echo "::error::Nix has settings the action did not write (nix.custom.conf, FlakeHub or Determinate)"
    status=1
fi

length=$(nix eval --expr '[ 1 2 ] |> builtins.length')
if [[ ${length} != 2 ]]; then
    echo "::error::[ 1 2 ] |> builtins.length gave ${length}, expected 2"
    status=1
fi

exit "${status}"
