#!/usr/bin/env bash
# OpenTermuxCode: recycle the active WARP backend and wait until healthy.
# Used as `recycleCmd` by the opencode-warp-retry plugin.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
ouc_backend_recycle "$DEST" "$PROXY"

# usque recycles asynchronously (stop + warp-start in the background).
case "$OUC_WARP_BACKEND" in
  usque)
    i=0
    while [ "$i" -lt 50 ]; do
      sleep 1
      ouc_backend_healthy "$PROXY" && exit 0
      i=$((i+1))
    done
    exit 1
    ;;
  *) exit 0 ;;
esac
