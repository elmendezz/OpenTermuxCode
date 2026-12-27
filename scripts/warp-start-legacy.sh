#!/usr/bin/env bash
# OpenTermuxCode: start the WARP tunnel daemon (usque or warp-minimal) + guard.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
PORT="$(ouc_proxy_port "$PROXY")"
BIN="${OUC_WARP_BIN:-$DEST/bin/$OUC_BIN_NAME}"
CONF="$(ouc_config_path "$DEST")"
RUN="$DEST/run"
LOGS="$DEST/logs"
GUARD="$DEST/guard"
PIDFILE="$RUN/$OUC_RUN_NAME.pid"

mkdir -p "$RUN" "$LOGS" "$GUARD" "$DEST/etc" 2>/dev/null || true
ouc_serialize "$DEST"

if [ -f "$DEST/.no-warp" ]; then
  echo "[warn] $(t ws_disabled "$DEST/.no-warp")"
  exit 0
fi

health() { ouc_backend_healthy "$PROXY"; }
alive() { ouc_backend_alive "$PROXY"; }

# minimal needs its pool warmed (>= 2 healthy exits) to serve reliably.
pool_ready() {
  [ "$OUC_WARP_BACKEND" = minimal ] || return 0
  local i
  for i in 1 2 3 4 5 6 7 8; do
    curl -s --noproxy '*' -m 2 "$PROXY/health" 2>/dev/null | grep -qE '"healthy":[2-9]' && return 0
    sleep 1
  done
  return 1
}

pgrep_bin() { pgrep -f "$BIN" 2>/dev/null | head -n1; }

if health && [ -n "$(pgrep_bin)" ]; then
  pool_ready || true
  echo "[ok] $(t ws_already "$OUC_WARP_BACKEND")"
  exit 0
fi

# Stop a stale daemon / free the port before starting.
if alive || [ -n "$(pgrep_bin)" ]; then
  echo "[..] $(t ws_stop_old)"
  pkill -f "$BIN" >/dev/null 2>&1 || true
  if [ -f "$PIDFILE" ]; then kill "$(cat "$PIDFILE" 2>/dev/null)" >/dev/null 2>&1 || true; fi
  rm -f "$PIDFILE"
  i=0
  while alive && [ "$i" -lt 10 ]; do sleep 1; i=$((i+1)); done
  if alive; then
    echo "[err] $(t ws_port_busy "$PORT" "$OUC_BIN_NAME")"
    exit 1
  fi
  sleep 1
fi

if [ ! -x "$BIN" ]; then
  echo "[err] $(t ws_bin_missing "$BIN")"
  exit 1
fi
chmod 700 "$BIN" 2>/dev/null || true

if [ "$OUC_USE_PROOT" = 1 ] && ! command -v proot >/dev/null 2>&1; then
  echo "[err] $(t ws_no_proot)"
  exit 1
fi

# usque needs a registered device config first (DNS goes through proot binds).
if [ "$OUC_WARP_BACKEND" = usque ] && [ ! -s "$CONF" ]; then
  echo "[..] $(t ws_register)"
  if ! ouc_register_usque "$BIN" "$CONF"; then
    echo "[err] $(t ws_register_fail)"
    exit 1
  fi
fi

ouc_daemon_argv "$CONF" "$PORT"
CMD=()
if [ "$OUC_USE_PROOT" = 1 ]; then
  CMD=(proot -b "$DEST/etc/resolv.conf:/etc/resolv.conf" -b "$DEST/etc/hosts:/etc/hosts" "$BIN" "${OUC_ARGV[@]}")
else
  CMD=("$BIN" "${OUC_ARGV[@]}")
fi

# usque's Go runtime crashes on 32-bit ARM (runtime.pMask.set / fatal index
# out of range in the scheduler); GOMAXPROCS=1 avoids the parallel GC/scheduler
# path on armv7.
if [ "$OUC_WARP_BACKEND" = usque ] && [ "$OUC_ARCH" = armv7 ]; then
  export GOMAXPROCS="${GOMAXPROCS:-1}"
fi

echo "[..] $(t ws_starting "$OUC_BIN_NAME" "$PORT")"
if [ -n "${OUC_CA:-}" ] && [ -s "$OUC_CA" ]; then
  SSL_CERT_FILE="$OUC_CA" nohup "${CMD[@]}" 9>&- >> "$LOGS/daemon.log" 2>&1 &
else
  nohup "${CMD[@]}" 9>&- >> "$LOGS/daemon.log" 2>&1 &
fi
PID=$!
echo "$PID" > "$PIDFILE"

ok=0
i=0
while [ "$i" -lt 60 ]; do
  if health; then ok=1; break; fi
  kill -0 "$PID" 2>/dev/null || break
  sleep 1
  i=$((i+1))
done

if [ "$ok" != 1 ]; then
  echo "[err] $(t ws_fail)"
  if [ -s "$LOGS/daemon.log" ]; then
    echo "[..] $(t ws_logs "$LOGS/daemon.log")"
    tail -n 8 "$LOGS/daemon.log"
  fi
  if [ -s "$LOGS/$OUC_RUN_NAME.log" ]; then
    echo "[..] $(t ws_logs "$LOGS/$OUC_RUN_NAME.log")"
    tail -n 8 "$LOGS/$OUC_RUN_NAME.log"
  fi
  [ "$OUC_OS" = android ] && echo "[i] $(t ws_hint_android)"
  kill "$PID" 2>/dev/null || true
  pkill -f "$BIN" >/dev/null 2>&1 || true
  rm -f "$PIDFILE"
  exit 1
fi

if [ "$OUC_WARP_BACKEND" = minimal ]; then pool_ready || true; fi

if ! pgrep -f "$DEST/scripts/warp-guard.sh" >/dev/null 2>&1; then
  nohup bash "$DEST/scripts/warp-guard.sh" 9>&- >> "$LOGS/guard.log" 2>&1 &
  echo $! > "$RUN/guard.pid"
fi

VER="$(ouc_bin_version "$BIN" 2>/dev/null || true)"
echo "[ok] $(t ws_ok "$OUC_BIN_NAME" "${VER:-unknown}" "$PORT")"
exit 0
