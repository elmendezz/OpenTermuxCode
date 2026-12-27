#!/usr/bin/env bash
# OpenTermuxCode: background guard. Watches opencode's log for free-limit
# errors and rotates the WARP exit even when the retry plugin is not loaded.
# It is also the tunnel watchdog: if the proxy dies or stops carrying WARP
# traffic, it restarts the backend (keeping itself alive across recycles).
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
LOGF="${OTC_OPENCODE_LOG:-$HOME/.local/share/opencode/log/opencode.log}"
STATE="$DEST/guard"
OFF_FILE="$STATE/offset"
LAST_FILE="$STATE/last-rotate"
HEAL_FILE="$STATE/last-heal"
GLOG="$STATE/guard.log"
COOLDOWN="${OUC_GUARD_COOLDOWN:-90}"
HEAL_COOLDOWN="${OUC_GUARD_HEAL_COOLDOWN:-45}"
mkdir -p "$STATE" 2>/dev/null || true

off="$(cat "$OFF_FILE" 2>/dev/null || echo 0)"
case "$off" in ''|*[!0-9]*) off=0 ;; esac
echo "[$(date '+%F %T')] guard started (backend $OUC_WARP_BACKEND, cooldown ${COOLDOWN}s)" >> "$GLOG"

tick=0
fails=0
while :; do
  sleep 15
  tick=$((tick + 1))

  # --- tunnel watchdog -------------------------------------------------------
  if [ -f "$DEST/.no-warp" ]; then
    fails=0
  else
    if ouc_backend_alive "$PROXY"; then
      # Full WARP health check every 4th tick (~60s); cheap port probe always.
      if [ $((tick % 4)) -eq 0 ]; then
        if ouc_backend_healthy "$PROXY"; then fails=0; else fails=$((fails + 1)); fi
      fi
    else
      fails=$((fails + 2))
    fi
    if [ "$fails" -ge 2 ]; then
      fails=0
      now_h="$(date +%s)"
      last_h="$(cat "$HEAL_FILE" 2>/dev/null || echo 0)"
      case "$last_h" in ''|*[!0-9]*) last_h=0 ;; esac
      if [ $((now_h - last_h)) -ge "$HEAL_COOLDOWN" ]; then
        echo "$now_h" > "$HEAL_FILE"
        echo "[$(date '+%F %T')] tunnel down, restarting WARP" >> "$GLOG"
        ouc_backend_recycle "$DEST" "$PROXY" >> "$GLOG" 2>&1
      fi
    fi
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
    if ! ouc_backend_recycle "$DEST" "$PROXY" >> "$GLOG" 2>&1; then
      echo "[$(date '+%F %T')] $(t gd_fail)" >> "$GLOG"
    fi
  else
    echo "[$(date '+%F %T')] $(t gd_cooldown "$((COOLDOWN - (now - last)))")" >> "$GLOG"
  fi
done
