#!/usr/bin/env bash
# OpenTermuxCode: stop the tunnel layer (WARP/Tor pool on usque, legacy
# single tunnel otherwise) and its guard.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

if [ "$OUC_WARP_BACKEND" != usque ]; then
  exec bash "$DEST/scripts/warp-stop-legacy.sh" "$@"
fi

if [ -t 1 ]; then echo "[..] $(t wst_stop)"; fi
bash "$DEST/scripts/pool.sh" stop
echo "[ok] $(t wst_ok)"
exit 0
