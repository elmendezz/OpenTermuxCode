#!/usr/bin/env bash
# OpenTermuxCode: background guard (usque pool edition). Every tick it lets
# the pool heal itself (router, warm exits, refill in background), and it
# watches opencode's log for free-limit errors to switch to the next exit
# even when the retry plugin is not loaded.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

if [ "$OUC_WARP_BACKEND" != usque ]; then
  exec bash "$DEST/scripts/warp-guard-legacy.sh" "$@"
fi

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
LOGF="${OTC_OPENCODE_LOG:-$HOME/.local/share/opencode/log/opencode.log}"
STATE="$DEST/guard"
OFF_FILE="$STATE/offset"
LAST_FILE="$STATE/last-rotate"
GLOG="$STATE/guard.log"
COOLDOWN="${OUC_GUARD_COOLDOWN:-90}"
mkdir -p "$STATE" 2>/dev/null || true

off="$(cat "$OFF_FILE" 2>/dev/null || echo 0)"
case "$off" in ''|*[!0-9]*) off=0 ;; esac
echo "[$(date '+%F %T')] guard started (backend $OUC_WARP_BACKEND pool, cooldown ${COOLDOWN}s)" >> "$GLOG"

while :; do
  sleep 15

  # --- pool watchdog / refill ------------------------------------------------
  if [ ! -f "$DEST/.no-warp" ]; then
    bash "$DEST/scripts/pool.sh" tick >> "$GLOG" 2>&1
  fi

  # --- free-limit watcher (opencode log) --------------------------------------
  [ -f "$DEST/.no-warp" ] && continue
  [ -f "$LOGF" ] || continue
  size="$(wc -c < "$LOGF" 2>/dev/null | tr -d ' ')"
  case "$size" in ''|*[!0-9]*) continue ;; esac
  [ "$size" -lt "$off" ] && off=0
  [ "$size" -gt "$off" ] || continue
  hit="$(tail -c "+$((off + 1))" "$LOGF" 2>/dev/null | head -c $((size - off)) \
    | grep -aiE 'level=ERROR.*(QuotaExceeded|Free usage limit reached|FreeUsageLimitError|provider\.free-limit)' | tail -n1)"
  off="$size"
  echo "$off" > "$OFF_FILE"
  [ -n "$hit" ] || continue
  now="$(date +%s)"
  last="$(cat "$LAST_FILE" 2>/dev/null || echo 0)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  if [ $((now - last)) -ge "$COOLDOWN" ]; then
    echo "$now" > "$LAST_FILE"
    echo "[$(date '+%F %T')] $(t gd_hit)" >> "$GLOG"
    if ! OUC_POOL_WAIT="${OUC_POOL_WAIT:-60}" bash "$DEST/scripts/pool.sh" next >> "$GLOG" 2>&1; then
      echo "[$(date '+%F %T')] $(t gd_fail)" >> "$GLOG"
    fi
  else
    echo "[$(date '+%F %T')] $(t gd_cooldown "$((COOLDOWN - (now - last)))")" >> "$GLOG"
  fi
done
