#!/usr/bin/env bash
# Install one executable from a release tarball after verifying its hash.
#
# Usage: install-binary.sh
# Env:
#   ARCHIVE_URL     https URL of a .tar.gz archive.
#   ARCHIVE_SHA256  expected sha256 of the archive; a mismatch aborts.
#   ARCHIVE_MEMBER  path of the executable inside the archive.
#   INSTALL_NAME    file name to install it as.
#   BIN_DIR         destination directory, created if missing.
set -euo pipefail

: "${ARCHIVE_URL:?ARCHIVE_URL is required}"
: "${ARCHIVE_SHA256:?ARCHIVE_SHA256 is required}"
: "${ARCHIVE_MEMBER:?ARCHIVE_MEMBER is required}"
: "${INSTALL_NAME:?INSTALL_NAME is required}"
: "${BIN_DIR:?BIN_DIR is required}"

work=$(mktemp -d)
trap 'rm -rf "${work}"' EXIT

curl -fsSL --proto '=https' --tlsv1.2 -o "${work}/archive.tar.gz" "${ARCHIVE_URL}"
echo "${ARCHIVE_SHA256}  ${work}/archive.tar.gz" | sha256sum --check --strict

mkdir "${work}/extract"
tar -xzf "${work}/archive.tar.gz" -C "${work}/extract" "${ARCHIVE_MEMBER}"
mkdir -p "${BIN_DIR}"
install -m 0755 "${work}/extract/${ARCHIVE_MEMBER}" "${BIN_DIR}/${INSTALL_NAME}"
