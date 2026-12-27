#!/usr/bin/env bash
# OpenTermuxCode: start the tunnel layer. On usque (Termux) this brings up
# the WARP/Tor pool behind the local router; other backends use the legacy
# single-tunnel starter.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

if [ "$OUC_WARP_BACKEND" != usque ]; then
  exec bash "$DEST/scripts/warp-start-legacy.sh" "$@"
fi

if [ -f "$DEST/.no-warp" ]; then
  echo "[warn] $(t ws_disabled "$DEST/.no-warp")"
  exit 0
fi

# Repair the armv7 web UI archive before the server boots (no-op elsewhere).
otc_ensure_app_archive || true

exec bash "$DEST/scripts/pool.sh" start
