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
RESTART_LAST="$STATE/last-restart"
GLOG="$STATE/guard.log"
COOLDOWN="${OUC_GUARD_COOLDOWN:-90}"
RESTART_COOLDOWN="${OUC_GUARD_RESTART_COOLDOWN:-180}"
PROXY_HP="${PROXY#*://}"
PROXY_HP="${PROXY_HP%%/*}"
mkdir -p "$STATE" 2>/dev/null || true

service_pid() {
  local f pid
  for f in "$HOME/.local/state/opencode/service.json" "$HOME/.config/opencode/service.json"; do
    [ -f "$f" ] || continue
    pid="$(tr '\n' ' ' < "$f" 2>/dev/null \
      | sed -n 's/.*"pid"[[:space:]]*:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -n1)"
    if [ -n "$pid" ]; then printf '%s\n' "$pid"; return 0; fi
  done
  return 1
}

opencode_service_env_ok() {
  local pid env_lines
  pid="$(service_pid 2>/dev/null || true)"
  [ -n "$pid" ] || return 0
  [ -d "/proc/$pid" ] || return 0
  env_lines="$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null || true)"
  [ -n "$env_lines" ] || return 0
  printf '%s\n' "$env_lines" \
    | grep -E '^(HTTPS_PROXY|https_proxy|HTTP_PROXY|http_proxy|ALL_PROXY|all_proxy)=' \
    | grep -qF "$PROXY_HP" || return 1
  printf '%s\n' "$env_lines" | grep -q '^NODE_USE_ENV_PROXY=1$' || return 1
  printf '%s\n' "$env_lines" | grep -q '^NODE_OPTIONS=.*--tls-cipher-list=' || return 1
  return 0
}

heal_service_env() {
  local now last shim
  now="$(date +%s)"
  last="$(cat "$RESTART_LAST" 2>/dev/null || echo 0)"
  case "$last" in ''|*[!0-9]*) last=0 ;; esac
  [ $((now - last)) -ge "$RESTART_COOLDOWN" ] || return 0
  echo "$now" > "$RESTART_LAST"
  echo "[$(date '+%F %T')] $(t gd_env_fix)" >> "$GLOG"
  shim="$HOME/.local/bin/opencode"
  if [ ! -x "$shim" ]; then
    echo "[$(date '+%F %T')] $(t gd_env_fail)" >> "$GLOG"
    return 0
  fi
  if OC_MENU_SKIP=1 OTC_MENU_SKIP=1 timeout 150 "$shim" service restart >> "$GLOG" 2>&1 \
    && opencode_service_env_ok; then
    echo "[$(date '+%F %T')] $(t gd_env_ok)" >> "$GLOG"
  else
    echo "[$(date '+%F %T')] $(t gd_env_fail)" >> "$GLOG"
  fi
}

off="$(cat "$OFF_FILE" 2>/dev/null || echo 0)"
case "$off" in ''|*[!0-9]*) off=0 ;; esac
echo "[$(date '+%F %T')] guard started (backend $OUC_WARP_BACKEND pool, cooldown ${COOLDOWN}s)" >> "$GLOG"

while :; do
  sleep 15

  # --- pool watchdog / refill ------------------------------------------------
  if [ ! -f "$DEST/.no-warp" ]; then
    bash "$DEST/scripts/pool.sh" tick >> "$GLOG" 2>&1
  fi

  # --- OpenCode service proxy-env watchdog -----------------------------------
  # A daemon started without the lane env ignores the proxy and hits the
  # free-model limit on the direct IP no matter how many times exits rotate.
  [ -f "$DEST/.no-warp" ] && continue
  if ! opencode_service_env_ok; then
    heal_service_env
  fi

  # --- free-limit watcher (opencode log) --------------------------------------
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
