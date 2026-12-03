#!/usr/bin/env bash
# Install one executable from a release tarball after verifying its hash.
#
# Usage: install-binary.sh URL SHA256 MEMBER NAME BIN_DIR
#   URL      https URL of a .tar.gz archive.
#   SHA256   expected sha256 of the archive; a mismatch aborts.
#   MEMBER   path of the executable inside the archive.
#   NAME     file name to install it as.
#   BIN_DIR  destination directory.
set -euo pipefail

url=${1:?usage: install-binary.sh URL SHA256 MEMBER NAME BIN_DIR}
sha256=${2:?usage: install-binary.sh URL SHA256 MEMBER NAME BIN_DIR}
member=${3:?usage: install-binary.sh URL SHA256 MEMBER NAME BIN_DIR}
name=${4:?usage: install-binary.sh URL SHA256 MEMBER NAME BIN_DIR}
bin_dir=${5:?usage: install-binary.sh URL SHA256 MEMBER NAME BIN_DIR}

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

curl -fsSL --proto '=https' --tlsv1.2 -o "${work}/archive.tar.gz" "${url}"
echo "${sha256}  ${work}/archive.tar.gz" | sha256sum --check --strict

mkdir "${work}/extract"
tar -xzf "${work}/archive.tar.gz" -C "${work}/extract" "${member}"
mkdir -p "${bin_dir}"
install -m 0755 "${work}/extract/${member}" "${bin_dir}/${name}"
