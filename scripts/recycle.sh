#!/usr/bin/env bash
# OpenTermuxCode: rotate the egress exit. Used as `recycleCmd` by the
# opencode-warp-retry plugin. On usque it asks the pool for the next warm
# exit (Tor backup, then waits/refills if every WARP is spent); other
# backends keep the legacy single-tunnel recycle.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

if [ "$OUC_WARP_BACKEND" = usque ]; then
  exec bash "$DEST/scripts/pool.sh" next
fi

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
ouc_backend_recycle "$DEST" "$PROXY"
exit 0
