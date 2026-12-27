#!/usr/bin/env bash
# OpenTermuxCode one-line bootstrap:
#   curl -fsSL https://raw.githubusercontent.com/elmendezz/OpenTermuxCode/main/get.sh | bash
# Downloads the repo tarball (no git needed) and runs install.sh with any args.
set -u

REPO="${OTC_REPO:-elmendezz/OpenTermuxCode}"
BRANCH="${OTC_BRANCH:-main}"
TMPBASE="${TMPDIR:-${PREFIX:-/tmp}/tmp}"
TMP="$TMPBASE/otc-install.$$"
URL="https://codeload.github.com/$REPO/tar.gz/refs/heads/$BRANCH"

fetch() {
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --noproxy '*' "$URL"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO- "$URL"
  else
    return 1
  fi
}

mkdir -p "$TMP" 2>/dev/null || { echo "Could not create $TMP" >&2; exit 1; }
if ! fetch | tar -xz -C "$TMP" --strip-components=1; then
  echo "Could not download OpenTermuxCode ($REPO@$BRANCH)." >&2
  echo "No se pudo descargar OpenTermuxCode ($REPO@$BRANCH)." >&2
  echo "Need curl or wget plus tar. / Se necesita curl o wget y tar." >&2
  rm -rf "$TMP"
  exit 1
fi

export OTC_SRC_TMP="$TMP"
exec bash "$TMP/install.sh" "$@"
