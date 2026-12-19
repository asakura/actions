#!/usr/bin/env bash
# Convert TOML on stdin to JSON on stdout.
#
# Usage: bump-sentinel-toml.sh < FILE.toml
# Uses the tomllib module of the Python standard library. Invalid TOML, or a
# value JSON cannot hold (a date), exits non-zero and prints nothing.
set -euo pipefail

exec python3 -I -c 'import json, sys, tomllib; json.dump(tomllib.load(sys.stdin.buffer), sys.stdout)'
