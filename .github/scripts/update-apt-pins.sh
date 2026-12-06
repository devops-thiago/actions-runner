#!/bin/bash
# Refresh the Ubuntu apt pins in the Dockerfile to the versions the archive
# currently serves for the pinned base image.
#
# Ubuntu removes superseded versions from the archive as soon as a security
# update lands, so a stale `pkg=version` pin breaks the image build outright
# ("Version '...' was not found"). Dependabot has no apt ecosystem, so this
# keeps the pins reproducible without letting them rot.
#
# Only pins written as `pkg=version \` on their own line are touched; the
# Docker CLI/buildx pins are ARGs and stay manual on purpose (the CLI tracks
# the host daemon's version).
#
# Usage: update-apt-pins.sh [Dockerfile]   (prints the changes, edits in place)
set -euo pipefail

DOCKERFILE="${1:-Dockerfile}"
PIN_RE='^[[:space:]]+([a-z0-9][a-z0-9.+-]*)=([^[:space:]"$]+)[[:space:]]*\\$'

BASE_IMAGE=$(awk '/^FROM / {print $2; exit}' "${DOCKERFILE}")
mapfile -t PKGS < <(grep -E "${PIN_RE}" "${DOCKERFILE}" | sed -E "s/${PIN_RE}/\1/")

if [ "${#PKGS[@]}" -eq 0 ]; then
  echo "ERROR: no apt pins found in ${DOCKERFILE}" >&2
  exit 1
fi

# Ask the base image itself, so the candidates match the release and the
# archive the build will actually use.
CANDIDATES=$(docker run --rm "${BASE_IMAGE}" bash -c '
  apt-get update -qq >/dev/null &&
  for p in "$@"; do
    printf "%s %s\n" "$p" "$(apt-cache policy "$p" | awk "/Candidate:/ {print \$2}")"
  done' _ "${PKGS[@]}")

# Escape a literal string for use inside an ERE (package names like g++ and
# Debian versions like 1:2.53.0-1ubuntu1.2 or 1.35+dfsg contain metachars).
ere_escape() { printf '%s' "$1" | sed 's/[][\\.*^$+?(){}|/]/\\&/g'; }

changed=0
while read -r pkg candidate; do
  if [ -z "${candidate}" ] || [ "${candidate}" = "(none)" ]; then
    echo "ERROR: ${pkg} has no candidate in ${BASE_IMAGE}" >&2
    exit 1
  fi
  pkg_re=$(ere_escape "${pkg}")
  current=$(grep -E "^[[:space:]]+${pkg_re}=" "${DOCKERFILE}" | sed -E "s/${PIN_RE}/\2/")
  if [ "${current}" != "${candidate}" ]; then
    echo "${pkg}: ${current} -> ${candidate}"
    cur_re=$(ere_escape "${current}")
    new_repl=$(printf '%s' "${candidate}" | sed 's/[&/\\]/\\&/g')
    sed -i -E "s/^([[:space:]]+${pkg_re})=${cur_re}([[:space:]]*\\\\)$/\1=${new_repl}\2/" "${DOCKERFILE}"
    changed=1
  fi
done <<< "${CANDIDATES}"

if [ "${changed}" -eq 0 ]; then
  echo "All ${#PKGS[@]} apt pins are current."
fi
