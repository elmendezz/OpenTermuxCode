#!/usr/bin/env bash
# OpenTermuxCode: upgrade the active WARP backend binary to the latest release.
# Works for both backends (usque for armv7/arm64/x64, warp-minimal for arm64/x64).
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
HERE="$(cd "$(dirname "$SELF")" && pwd)"
# shellcheck source=/dev/null
. "$HERE/i18n.sh"
# shellcheck source=/dev/null
. "$HERE/platform.sh"

BIN="$DEST/bin/$OUC_BIN_NAME"

bin_err() {
  case "$1" in
    1) t binerr1 ;;
    2) t binerr2 ;;
    3) t binerr3 ;;
    4) t binerr4 ;;
    5) t binerr5 ;;
    *) printf 'rc=%s\n' "$1" ;;
  esac
}

CUR="$(ouc_bin_version "$BIN" 2>/dev/null || echo unknown)"
LATEST="$(curl -fsSL --noproxy '*' -m 25 \
  "https://api.github.com/repos/$OUC_BACKEND_REPO/releases/latest" 2>/dev/null \
  | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1 || true)"
if [ -z "$LATEST" ]; then
  echo "[err] $(t up_latest_fail)"
  exit 1
fi

CUR_CMP="${CUR#v}"
LATEST_CMP="${LATEST#v}"
if [ "$CUR_CMP" = "$LATEST_CMP" ]; then
  echo "[ok] $(t up_uptodate "$CUR")"
  exit 0
fi
echo "[i] $(t up_current "$CUR" "$LATEST")"

# Point platform.sh at the release we are downloading.
if [ "$OUC_WARP_BACKEND" = usque ]; then OUC_USQUE_VER="$LATEST"; else OUC_WARP_VER="$LATEST"; fi
TMPBIN="$DEST/bin/.upgrade.$$"
echo "[..] $(t up_downloading "$(ouc_asset_name).$(ouc_archive_ext)")"
ouc_ensure_binary "$DEST/.no-bundle" "$TMPBIN"
rc=$?
if [ "$rc" != 0 ]; then
  echo "[err] $(t up_fail "$(bin_err "$rc")")"
  rm -f "$TMPBIN"
  exit 1
fi

NEWVER="$(ouc_bin_version "$TMPBIN" 2>/dev/null || echo "$LATEST")"
BACKUP="$BIN.bak.$(date +%Y%m%d%H%M%S)"

bash "$DEST/scripts/warp-stop.sh" >/dev/null 2>&1 || true
cp -p "$BIN" "$BACKUP" 2>/dev/null || true
mv -f "$TMPBIN" "$BIN"
chmod 700 "$BIN" 2>/dev/null || true

if bash "$DEST/scripts/warp-start.sh"; then
  # keep the 3 most recent backups
  ls -1t "$BIN".bak.* 2>/dev/null | tail -n +4 | while IFS= read -r old; do rm -f "$old"; done
  echo "[ok] $(t up_ok "$CUR" "$NEWVER")"
  exit 0
fi

if [ -f "$BACKUP" ]; then
  cp -p "$BACKUP" "$BIN"
  chmod 700 "$BIN" 2>/dev/null || true
  bash "$DEST/scripts/warp-start.sh" >/dev/null 2>&1 || true
  echo "[warn] $(t up_rollback "$(basename "$BACKUP")")"
fi
exit 1
