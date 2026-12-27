#!/usr/bin/env bash
# OpenTermuxCode: stop the WARP tunnel daemon and its guard.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

ouc_serialize "$DEST"

BIN="$DEST/bin/$OUC_BIN_NAME"
RUN="$DEST/run"

if [ -t 1 ]; then echo "[..] $(t wst_stop)"; fi

# Recycles keep the guard alive (OUC_KEEP_GUARD=1); an explicit stop kills it.
if [ "${OUC_KEEP_GUARD:-0}" != 1 ]; then
  if [ -f "$RUN/guard.pid" ]; then kill "$(cat "$RUN/guard.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$DEST/scripts/warp-guard.sh" 2>/dev/null || true
fi
if [ -f "$RUN/$OUC_RUN_NAME.pid" ]; then kill "$(cat "$RUN/$OUC_RUN_NAME.pid" 2>/dev/null)" 2>/dev/null || true; fi
pkill -f "$BIN" 2>/dev/null || true
sleep 1
# also catch legacy-named binaries of the other backend sitting on the port
pkill -f "$DEST/bin/usque" 2>/dev/null || true
pkill -f "$DEST/bin/warp-minimal" 2>/dev/null || true
rm -f "$RUN/guard.pid" "$RUN/$OUC_RUN_NAME.pid" "$RUN"/*.pid 2>/dev/null || true

echo "[ok] $(t wst_ok)"
exit 0
