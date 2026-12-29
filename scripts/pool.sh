#!/usr/bin/env bash
# OpenTermuxCode: WARP pool = 3 warm usque tunnels + 1 dedicated Tor backup
# behind the local fail-closed router (127.0.0.1:8789).
# Subcommands: start | stop | status | next | tick | refill-one <slot>
#   w1,w2,w3 -> usque on 127.0.0.1:8790/8791/8792 (etc/usque-1..3.json)
#   tor      -> dedicated Tor HTTPTunnelPort 127.0.0.1:19050 (user's own Tor untouched)
# Slot states live in run/pool/state.<slot>: free|exhausted|recycling|down.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

POOL_PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
POOL_PORT="$(ouc_proxy_port "$POOL_PROXY")"
POOL_DIR="$DEST/run/pool"
ETC="$DEST/etc"
LOGS="$DEST/logs"
BIN="${OUC_WARP_BIN:-$DEST/bin/$OUC_BIN_NAME}"
TOR_BIN="${OUC_TOR_BIN:-${PREFIX:-/data/data/com.termux/files/usr}/bin/tor}"
TOR_HTTP_PORT="${OUC_TOR_PORT:-19050}"
POOL_LOG="$LOGS/pool.log"
SELF="$DEST/scripts/pool.sh"
WARP_SLOTS="w1 w2 w3"
ALL_SLOTS="w1 w2 w3 tor"
SLOT_ORDER="w1 w2 w3 tor"

plog() { printf '[%s] %s\n' "$(date '+%F %T')" "$*" >> "$POOL_LOG" 2>/dev/null; }

slot_port() {
  case "$1" in
    w1) printf '8790\n' ;;
    w2) printf '8791\n' ;;
    w3) printf '8792\n' ;;
    tor) printf '%s\n' "$TOR_HTTP_PORT" ;;
  esac
}
slot_is_warp() { case "$1" in w1|w2|w3) return 0 ;; *) return 1 ;; esac; }
slot_conf() { printf '%s/usque-%s.json\n' "$ETC" "${1#w}"; }
slot_log() { printf '%s/%s.log\n' "$LOGS" "$1"; }

set_state() {
  printf '%s\n' "$2" > "$POOL_DIR/state.$1.tmp.$$" && mv -f "$POOL_DIR/state.$1.tmp.$$" "$POOL_DIR/state.$1"
}
get_state() { cat "$POOL_DIR/state.$1" 2>/dev/null | tr -d '[:space:]'; }
get_active() { cat "$POOL_DIR/active" 2>/dev/null | tr -d '[:space:]'; }
set_active() {
  printf '%s\n' "$1" > "$POOL_DIR/active.tmp.$$" && mv -f "$POOL_DIR/active.tmp.$$" "$POOL_DIR/active"
}

# Burnt-exit memory: quota counts per egress canon (IPv4 itself, IPv6 /64),
# so a free-limit marks the current canon burnt until the daily reset
# (~01:05 UTC) and next/refill skip burnt canons instead of wasting retries.
# Lines: "<canon> <expiry_epoch>". Shared with the retry plugin.
BURNT_FILE="$POOL_DIR/burnt"
BURNT_MAX=500
TURBO_JSON="$POOL_DIR/turbo.json" # shared openhop burnt list (hashes only), synced by turbo-sync.sh

burnt_canon() { # ip -> IPv4 itself, or IPv6 first 4 hextets + ::/64
  local ip="${1%%\%*}" head
  case "$ip" in
    *.*) printf '%s\n' "$ip" ;;
    *:*)
      head="${ip%%::*}"
      printf '%s\n' "$head" | awk -F: '{
        n = split($0, a, ":"); s = ""
        for (i = 1; i <= 4; i++) {
          v = (i <= n && a[i] != "") ? tolower(a[i]) : "0"
          s = (s == "") ? v : s ":" v
        }
        print s "::/64"
      }'
      ;;
    *) printf '%s\n' "$ip" ;;
  esac
}

burnt_reset_epoch() { # next daily reset ~01:05 UTC (3900s into the UTC day)
  local now sod reset
  now="$(date -u +%s)"
  sod=$((now - now % 86400))
  reset=$((sod + 3900))
  [ "$now" -ge "$reset" ] && reset=$((reset + 86400))
  printf '%s\n' "$reset"
}

burnt_add() { # canon -> record until next reset (best effort, prunes expired)
  local canon="$1" now tmp
  [ -n "$canon" ] || return 0
  mkdir -p "$POOL_DIR" 2>/dev/null || true
  now="$(date -u +%s)"
  tmp="$BURNT_FILE.tmp.$$"
  awk -v now="$now" '$2 + 0 > now { print $1, $2 }' "$BURNT_FILE" 2>/dev/null > "$tmp" || true
  awk -v c="$canon" '$1 == c { found = 1 } END { exit !found }' "$tmp" \
    || printf '%s %s\n' "$canon" "$(burnt_reset_epoch)" >> "$tmp"
  tail -n "$BURNT_MAX" "$tmp" > "$tmp.2" 2>/dev/null && mv -f "$tmp.2" "$BURNT_FILE"
  rm -f "$tmp"
}

turbo_listed() { # canon -> 0 if the shared openhop turbo list has it burnt
  [ "${OUC_TURBO:-1}" != 0 ] || return 1
  [ -n "$1" ] && [ -f "$TURBO_JSON" ] || return 1
  command -v sha256sum >/dev/null 2>&1 || return 1
  local canon="$1" now sod day h
  now="$(date -u +%s)"
  sod=$((now - now % 86400))
  day="$(date -u +%Y-%m-%d)"
  h="$(printf 'openhop-turbo:%s:%s' "$day" "$canon" | sha256sum | cut -c1-16)"
  grep -q "\"$h\"" "$TURBO_JSON" 2>/dev/null && return 0
  # Yesterday's entries stay valid until the 01:05 UTC reset.
  if [ "$now" -lt $((sod + 3900)) ]; then
    day="$(date -u -d "@$((sod - 86400))" +%Y-%m-%d 2>/dev/null || true)"
    [ -n "$day" ] || return 1
    h="$(printf 'openhop-turbo:%s:%s' "$day" "$canon" | sha256sum | cut -c1-16)"
    grep -q "\"$h\"" "$TURBO_JSON" 2>/dev/null && return 0
  fi
  return 1
}

burnt_contains() { # canon -> 0 if listed (local burnt file or shared turbo list) and unexpired
  local canon="$1" now
  [ -n "$canon" ] || return 1
  if [ -f "$BURNT_FILE" ]; then
    now="$(date -u +%s)"
    awk -v now="$now" -v c="$canon" '$1 == c && $2 + 0 > now { found = 1 } END { exit !found }' "$BURNT_FILE" 2>/dev/null && return 0
  fi
  turbo_listed "$canon"
}

port_open() { (exec 3<>"/dev/tcp/127.0.0.1/$1") >/dev/null 2>&1; }

trace_port() { # port timeout -> trace body
  curl -sS --noproxy '' -m "${2:-8}" -x "http://127.0.0.1:$1" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null
}
trace_ip() {
  trace_port "$1" "${2:-8}" | tr -d '\r' | sed -n 's/^ip=//p' | head -n1
}

# probe_slot SLOT [timeout] -> prints egress IP if the tunnel works.
# WARP slots must report warp=on; the Tor slot only needs a usable ip=.
probe_slot() {
  local slot="$1" t="${2:-8}" out ip
  out="$(trace_port "$(slot_port "$slot")" "$t")"
  ip="$(printf '%s\n' "$out" | tr -d '\r' | sed -n 's/^ip=//p' | head -n1)"
  [ -n "$ip" ] || return 1
  if slot_is_warp "$slot" && ! printf '%s\n' "$out" | tr -d '\r' | grep -q '^warp=on$'; then
    return 1
  fi
  printf '%s\n' "$ip"
}

stop_slot() {
  local slot="$1" pidfile="$POOL_DIR/$1.pid" pat pid i
  if slot_is_warp "$slot"; then pat="$(slot_conf "$slot")"; else pat="$ETC/torrc"; fi
  if [ -f "$pidfile" ]; then
    pid="$(cat "$pidfile" 2>/dev/null | tr -d '[:space:]')"
    [ -n "$pid" ] && kill -TERM -- "-$pid" 2>/dev/null || true
    [ -n "$pid" ] && kill -TERM "$pid" 2>/dev/null || true
  fi
  pkill -f "$pat" 2>/dev/null || true
  i=0
  while port_open "$(slot_port "$slot")" && [ "$i" -lt 8 ]; do sleep 0.5; i=$((i+1)); done
  if port_open "$(slot_port "$slot")"; then
    if [ -f "$pidfile" ]; then
      pid="$(cat "$pidfile" 2>/dev/null | tr -d '[:space:]')"
      [ -n "$pid" ] && kill -KILL -- "-$pid" 2>/dev/null || true
    fi
    pkill -9 -f "$pat" 2>/dev/null || true
    sleep 0.5
  fi
  rm -f "$pidfile"
}

ensure_warp_confs() {
  local base="$ETC/usque.json" n conf
  for n in 1 2 3; do
    conf="$ETC/usque-$n.json"
    [ -s "$conf" ] && continue
    if [ ! -s "$base" ]; then
      plog "registering usque device config"
      ouc_register_usque "$BIN" "$base" || { plog "usque register failed"; return 1; }
    fi
    [ -s "$base" ] || { plog "usque base config missing"; return 1; }
    cp -p "$base" "$conf"
  done
}

start_warp_slot() {
  local slot="$1" conf port cmd pid
  conf="$(slot_conf "$slot")"
  port="$(slot_port "$slot")"
  ouc_daemon_argv "$conf" "$port"
  if [ "$OUC_USE_PROOT" = 1 ]; then
    CMD=(proot -b "$ETC/resolv.conf:/etc/resolv.conf" -b "$ETC/hosts:/etc/hosts" "$BIN" "${OUC_ARGV[@]}")
  else
    CMD=("$BIN" "${OUC_ARGV[@]}")
  fi
  [ "$OUC_ARCH" = armv7 ] && export GOMAXPROCS="${GOMAXPROCS:-1}"
  if [ -n "${OUC_CA:-}" ] && [ -s "$OUC_CA" ]; then
    SSL_CERT_FILE="$OUC_CA" nohup setsid "${CMD[@]}" 9>&- 8>&- 7>&- >> "$(slot_log "$slot")" 2>&1 < /dev/null &
  else
    nohup setsid "${CMD[@]}" 9>&- 8>&- 7>&- >> "$(slot_log "$slot")" 2>&1 < /dev/null &
  fi
  pid=$!
  printf '%s\n' "$pid" > "$POOL_DIR/$slot.pid"
  kill -0 "$pid" 2>/dev/null
}

write_torrc() {
  mkdir -p "$DEST/var/tor" 2>/dev/null || true
  chmod 700 "$DEST/var/tor" 2>/dev/null || true
  cat > "$ETC/torrc" <<EOF
SocksPort 0
HTTPTunnelPort 127.0.0.1:$TOR_HTTP_PORT
ControlPort 127.0.0.1:19051
CookieAuthentication 1
MaxCircuitDirtiness 30
DataDirectory $DEST/var/tor
Log notice file $LOGS/tor.log
EOF
}

start_tor() {
  write_torrc
  nohup setsid "$TOR_BIN" -f "$ETC/torrc" 9>&- 8>&- 7>&- >> "$(slot_log tor)" 2>&1 < /dev/null &
  printf '%s\n' "$!" > "$POOL_DIR/tor.pid"
  kill -0 "$(cat "$POOL_DIR/tor.pid")" 2>/dev/null
}

wait_slot() { # wait_slot SLOT TRIES [probe_timeout]
  local slot="$1" tries="$2" t="${3:-4}" i=0 ip pid
  while [ "$i" -lt "$tries" ]; do
    ip="$(probe_slot "$slot" "$t" 2>/dev/null || true)"
    if [ -n "$ip" ]; then printf '%s\n' "$ip"; return 0; fi
    if [ -f "$POOL_DIR/$slot.pid" ]; then
      pid="$(cat "$POOL_DIR/$slot.pid" 2>/dev/null | tr -d '[:space:]')"
      [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null || return 1
    fi
    sleep 1
    i=$((i+1))
  done
  return 1
}

kick_refill() {
  local slot="$1"
  nohup setsid bash -c 'exec 7>"$1/refill.$2.lock"; if command -v flock >/dev/null 2>&1; then flock -n 7 || exit 0; fi; bash "$3" refill-one "$2"' \
    _ "$POOL_DIR" "$slot" "$SELF" 9>&- 8>&- 7>&- >> "$POOL_LOG" 2>&1 < /dev/null &
}

start_router() {
  local slots
  slots="w1=$(slot_port w1),w2=$(slot_port w2),w3=$(slot_port w3),tor=$(slot_port tor)"
  if [ -f "$POOL_DIR/router.pid" ]; then kill "$(cat "$POOL_DIR/router.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$DEST/scripts/pool-router.mjs" 2>/dev/null || true
  local i=0
  while port_open "$POOL_PORT" && [ "$i" -lt 10 ]; do sleep 0.3; i=$((i+1)); done
  nohup setsid node "$DEST/scripts/pool-router.mjs" \
    --listen "127.0.0.1:$POOL_PORT" --state "$POOL_DIR/active" \
    --slots "$slots" --freeproxy-file "$POOL_DIR/freeproxy" \
    --log "$LOGS/router.log" 9>&- 8>&- 7>&- >> "$LOGS/router-err.log" 2>&1 < /dev/null &
  printf '%s\n' "$!" > "$POOL_DIR/router.pid"
  i=0
  while [ "$i" -lt 20 ]; do
    port_open "$POOL_PORT" && return 0
    kill -0 "$(cat "$POOL_DIR/router.pid" 2>/dev/null)" 2>/dev/null || return 1
    sleep 0.25
    i=$((i+1))
  done
  return 1
}

start_guard() {
  pgrep -f "$DEST/scripts/warp-guard.sh" >/dev/null 2>&1 && return 0
  nohup setsid bash "$DEST/scripts/warp-guard.sh" 9>&- 8>&- 7>&- >> "$LOGS/guard.log" 2>&1 < /dev/null &
  printf '%s\n' "$!" > "$DEST/run/guard.pid"
}

candidate_order() { # candidate_order PREV -> slots after PREV, then before PREV, PREV last
  local prev="${1:-}" s out="" seen=0
  if [ -z "$prev" ]; then printf '%s\n' "$SLOT_ORDER"; return 0; fi
  for s in $SLOT_ORDER; do
    if [ "$seen" = 1 ]; then out="$out $s"
    elif [ "$s" = "$prev" ]; then seen=1
    fi
  done
  for s in $SLOT_ORDER; do
    [ "$s" = "$prev" ] && { out="$out $s"; break; }
    out="$out $s"
  done
  printf '%s\n' "$out" | sed 's/^ //'
}

# --- subcommands -------------------------------------------------------------

cmd_start() {
  if [ -f "$DEST/.no-warp" ]; then
    echo "[warn] $(t ws_disabled "$DEST/.no-warp")"
    exit 0
  fi
  mkdir -p "$POOL_DIR" "$LOGS" "$ETC" "$DEST/var" 2>/dev/null || true
  ouc_serialize "$DEST"

  # Already healthy? Leave sockets alone.
  local cur rip
  cur="$(get_active)"
  if port_open "$POOL_PORT" && [ -n "$cur" ] && [ "$(get_state "$cur")" = free ]; then
    rip="$(trace_ip "$POOL_PORT" 8)"
    if [ -n "$rip" ]; then
      start_guard
      echo "[ok] pool already running (active $cur, ip $rip)"
      exit 0
    fi
  fi

  if [ ! -x "$BIN" ]; then echo "[err] $(t ws_bin_missing "$BIN")"; exit 1; fi
  if [ "$OUC_USE_PROOT" = 1 ] && ! command -v proot >/dev/null 2>&1; then
    echo "[err] $(t ws_no_proot)"; exit 1
  fi
  if ! command -v node >/dev/null 2>&1; then
    echo "[err] node not found (needed for pool-router.mjs)"; exit 1
  fi

  # Tear down legacy single-tunnel daemon, old guard, old router.
  if [ -f "$DEST/run/guard.pid" ]; then kill "$(cat "$DEST/run/guard.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$DEST/scripts/warp-guard.sh" 2>/dev/null || true
  if [ -f "$DEST/run/usque.pid" ]; then kill "$(cat "$DEST/run/usque.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$ETC/usque.json" 2>/dev/null || true
  if [ -f "$POOL_DIR/router.pid" ]; then kill "$(cat "$POOL_DIR/router.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$DEST/scripts/pool-router.mjs" 2>/dev/null || true
  local i=0
  while port_open "$POOL_PORT" && [ "$i" -lt 10 ]; do sleep 0.3; i=$((i+1)); done
  if port_open "$POOL_PORT"; then echo "[err] port $POOL_PORT is busy"; exit 1; fi

  if ! ensure_warp_confs; then echo "[err] $(t ws_register_fail)"; exit 1; fi

  # Warm WARP slots.
  local s ip ok
  for s in $WARP_SLOTS; do
    if [ "$(get_state "$s")" = free ] && ip="$(probe_slot "$s" 6 2>/dev/null || true)" && [ -n "$ip" ]; then
      printf '%s\n' "$ip" > "$POOL_DIR/ip.$s"
      plog "start: $s warm ip=$ip"
      continue
    fi
    set_state "$s" recycling
    stop_slot "$s"
    if start_warp_slot "$s" && ip="$(wait_slot "$s" 25 4 2>/dev/null || true)" && [ -n "$ip" ]; then
      printf '%s\n' "$ip" > "$POOL_DIR/ip.$s"
      set_state "$s" free
      plog "start: $s ready ip=$ip"
    else
      set_state "$s" down
      stop_slot "$s"
      plog "start: $s failed"
      kick_refill "$s"
    fi
  done

  # Tor slot (dedicated instance; never touches the user's own Tor on 9050).
  if [ ! -x "$TOR_BIN" ]; then
    plog "start: tor binary not found at $TOR_BIN"
    set_state tor down
  else
    if [ "$(get_state tor)" = free ] && ip="$(probe_slot tor 8 2>/dev/null || true)" && [ -n "$ip" ]; then
      printf '%s\n' "$ip" > "$POOL_DIR/ip.tor"
      plog "start: tor warm ip=$ip"
    else
      set_state tor recycling
      stop_slot tor
      if start_tor && ip="$(wait_slot tor 25 4 2>/dev/null || true)" && [ -n "$ip" ]; then
        printf '%s\n' "$ip" > "$POOL_DIR/ip.tor"
        set_state tor free
        plog "start: tor ready ip=$ip"
      else
        # Tor can take minutes to bootstrap; keep trying in background.
        set_state tor recycling
        plog "start: tor still bootstrapping"
        kick_refill tor
      fi
    fi
  fi

  if ! start_router; then
    plog "start: router failed on port $POOL_PORT"
    echo "[err] pool router failed on 127.0.0.1:$POOL_PORT"
    exit 1
  fi

  # Pick an active slot.
  cur="$(get_active)"
  if [ -z "$cur" ] || [ "$(get_state "$cur")" != free ] || [ ! -s "$POOL_DIR/ip.$cur" ]; then
    local pick="" sip=""
    for s in $SLOT_ORDER; do
      [ "$(get_state "$s")" = free ] || continue
      sip="$(cat "$POOL_DIR/ip.$s" 2>/dev/null | tr -d '[:space:]')"
      if [ -n "$sip" ] && burnt_contains "$(burnt_canon "$sip")"; then continue; fi
      pick="$s"; break
    done
    if [ -n "$pick" ]; then set_active "$pick"; else rm -f "$POOL_DIR/active"; fi
  fi

  # Wait briefly until traffic actually flows through the router.
  rip=""
  for i in 1 2 3 4 5 6 7 8; do
    rip="$(trace_ip "$POOL_PORT" 4)"
    [ -n "$rip" ] && break
  done

  start_guard
  cur="$(get_active)"
  if [ -n "$rip" ]; then
    plog "start: pool up (active ${cur:-none}, ip $rip)"
    echo "[ok] pool ready (active ${cur:-none}, ip $rip)"
    exit 0
  fi
  plog "start: pool up but router has no egress yet (active ${cur:-none})"
  echo "[warn] pool starting (active ${cur:-none}, no egress yet)"
  exit 0
}

cmd_next() {
  mkdir -p "$POOL_DIR" "$LOGS" 2>/dev/null || true
  if command -v flock >/dev/null 2>&1; then
    exec 8>>"$POOL_DIR/next.lock"
    if [ "${OUC_POOL_NONBLOCK:-0}" = 1 ]; then
      flock -n 8 || return 1
    else
      flock -w 235 8 || { plog "next: lock timeout"; return 1; }
    fi
  fi
  local prev prev_ip prev_canon="" s ip deadline cand=""
  prev="$(get_active)"
  prev_ip=""
  if [ -n "$prev" ]; then prev_ip="$(cat "$POOL_DIR/ip.$prev" 2>/dev/null | tr -d '[:space:]')"; fi
  if [ -n "$prev" ]; then
    set_state "$prev" exhausted
    plog "next: $prev exhausted (ip=${prev_ip:-?})"
  fi
  if [ -n "$prev_ip" ]; then
    prev_canon="$(burnt_canon "$prev_ip")"
    if [ "${OUC_POOL_NO_BURN:-0}" != 1 ]; then
      burnt_add "$prev_canon"
      plog "next: burnt $prev_canon (from $prev $prev_ip)"
      # Report to the shared openhop turbo list BEFORE switching, while the
      # router still exits through prev (the server only stores matches).
      if [ -x "$DEST/scripts/turbo-sync.sh" ]; then
        local tmode=w
        slot_is_warp "$prev" || tmode=t
        nohup setsid bash "$DEST/scripts/turbo-sync.sh" report "$tmode" "$prev_ip" 9>&- 8>&- 7>&- >> "$POOL_LOG" 2>&1 < /dev/null &
      fi
    fi
  fi
  deadline=$(( $(date +%s) + ${OUC_POOL_WAIT:-200} ))
  while :; do
    for s in $(candidate_order "$prev"); do
      [ "$(get_state "$s")" = free ] || continue
      ip="$(probe_slot "$s" 6 2>/dev/null || true)"
      if [ -z "$ip" ]; then
        set_state "$s" exhausted
        plog "next: $s free but unhealthy; refilling"
        kick_refill "$s"
        continue
      fi
      if [ -n "$prev_canon" ] && [ "$(burnt_canon "$ip")" = "$prev_canon" ]; then
        set_state "$s" exhausted
        plog "next: $s has same /64 as prev ($ip); refilling"
        kick_refill "$s"
        continue
      fi
      if burnt_contains "$(burnt_canon "$ip")"; then
        set_state "$s" exhausted
        plog "next: $s ip $ip is burnt; refilling"
        kick_refill "$s"
        continue
      fi
      cand="$s"
      break
    done
    if [ -n "$cand" ]; then
      printf '%s\n' "$ip" > "$POOL_DIR/ip.$cand"
      set_active "$cand"
      [ -n "$prev" ] && kick_refill "$prev"
      plog "next: ${prev:-none} ${prev_ip:-?} -> $cand $ip"
      local i rip
      for i in $(seq 1 20); do
        rip="$(trace_ip "$POOL_PORT" 4)"
        [ "$rip" = "$ip" ] && break
        sleep 0.5
      done
      echo "[ok] switched ${prev:-none} -> $cand ($ip)"
      return 0
    fi
    # Nothing free: nudge refills for every non-active slot.
    for s in $ALL_SLOTS; do
      [ "$s" = "$prev" ] && continue
      case "$(get_state "$s")" in free) ;; *) kick_refill "$s" ;; esac
    done
    if [ "$(date +%s)" -ge "$deadline" ]; then
      plog "next: timed out waiting for a tunnel"
      echo "[err] no tunnel available"
      return 1
    fi
    sleep 2
  done
}

cmd_refill_one() {
  local slot="${1:-}" act old attempts a ip pid wait_s
  [ -n "$slot" ] || return 1
  mkdir -p "$POOL_DIR" "$LOGS" 2>/dev/null || true
  act="$(get_active)"
  [ "$act" = "$slot" ] && return 0
  old="$(cat "$POOL_DIR/ip.$slot" 2>/dev/null | tr -d '[:space:]')"
  if slot_is_warp "$slot"; then attempts="${OUC_POOL_REFILL_ATTEMPTS:-4}"; wait_s="${OUC_POOL_WARP_WAIT:-30}"; else attempts="${OUC_POOL_REFILL_ATTEMPTS:-3}"; wait_s="${OUC_POOL_TOR_WAIT:-120}"; fi
  set_state "$slot" recycling
  for a in $(seq 1 "$attempts"); do
    [ "$(get_active)" = "$slot" ] && return 0
    if [ "$slot" = tor ] && [ ! -x "$TOR_BIN" ]; then
      set_state "$slot" down
      plog "refill $slot: tor binary missing"
      return 1
    fi
    stop_slot "$slot"
    if slot_is_warp "$slot"; then
      start_warp_slot "$slot" || { plog "refill $slot: spawn failed ($a/$attempts)"; sleep 1; continue; }
    else
      start_tor || { plog "refill $slot: spawn failed ($a/$attempts)"; sleep 1; continue; }
    fi
    ip="$(wait_slot "$slot" "$wait_s" 4 2>/dev/null || true)"
    if [ -z "$ip" ]; then
      plog "refill $slot: no egress yet on attempt $a/$attempts"
      stop_slot "$slot"
      continue
    fi
    # OpenHop clone: never mark a same-/64 or burnt egress free, not even on
    # the last attempt -- the slot goes down and the pool pauses instead of
    # resuming chats onto a spent address.
    if [ -n "$old" ] && [ "$(burnt_canon "$ip")" = "$(burnt_canon "$old")" ]; then
      plog "refill $slot: same /64 as before ($ip) on attempt $a/$attempts; retrying"
      stop_slot "$slot"; continue
    fi
    if burnt_contains "$(burnt_canon "$ip")"; then
      plog "refill $slot: ip $ip is burnt; retrying"
      stop_slot "$slot"; continue
    fi
    printf '%s\n' "$ip" > "$POOL_DIR/ip.$slot"
    set_state "$slot" free
    plog "refill $slot: ready ip=$ip (was ${old:-none})"
    return 0
  done
  set_state "$slot" down
  plog "refill $slot: giving up (down)"
  return 1
}

cmd_tick() {
  [ -f "$DEST/.no-warp" ] && return 0
  mkdir -p "$POOL_DIR" "$LOGS" 2>/dev/null || true
  if ! port_open "$POOL_PORT"; then
    plog "tick: router down; restarting pool"
    nohup setsid bash "$DEST/scripts/warp-start.sh" 9>&- 8>&- 7>&- >> "$LOGS/pool-tick.log" 2>&1 < /dev/null &
    return 0
  fi
  local rip cur s st
  rip="$(trace_ip "$POOL_PORT" 10)"
  cur="$(get_active)"
  if [ -z "$rip" ]; then
    plog "tick: router has no egress (active ${cur:-none}); rotating"
    OUC_POOL_WAIT=0 OUC_POOL_NO_BURN=1 OUC_POOL_NONBLOCK=1 bash "$SELF" next >> "$POOL_LOG" 2>&1 || true
    cur="$(get_active)"
  fi
  for s in $ALL_SLOTS; do
    [ "$s" = "$cur" ] && continue
    st="$(get_state "$s")"
    case "$st" in
      free)
        if ! probe_slot "$s" 5 >/dev/null 2>&1; then
          set_state "$s" exhausted
          plog "tick: $s unhealthy; refilling"
          kick_refill "$s"
        fi
        ;;
      exhausted|down|recycling|"")
        kick_refill "$s"
        ;;
    esac
  done
  # opentermuxcode: keep the shared openhop turbo burnt list fresh (self-gating).
  if [ -x "$DEST/scripts/turbo-sync.sh" ]; then
    nohup setsid bash "$DEST/scripts/turbo-sync.sh" sync 9>&- 8>&- 7>&- >> "$LOGS/pool-tick.log" 2>&1 < /dev/null &
  fi
  return 0
}

cmd_stop() {
  mkdir -p "$POOL_DIR" 2>/dev/null || true
  if [ "${OUC_KEEP_GUARD:-0}" != 1 ]; then
    if [ -f "$DEST/run/guard.pid" ]; then kill "$(cat "$DEST/run/guard.pid" 2>/dev/null)" 2>/dev/null || true; fi
    pkill -f "$DEST/scripts/warp-guard.sh" 2>/dev/null || true
  fi
  if [ -f "$POOL_DIR/router.pid" ]; then kill "$(cat "$POOL_DIR/router.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$DEST/scripts/pool-router.mjs" 2>/dev/null || true
  local s
  for s in $ALL_SLOTS; do stop_slot "$s"; done
  # legacy single-tunnel leftovers
  if [ -f "$DEST/run/usque.pid" ]; then kill "$(cat "$DEST/run/usque.pid" 2>/dev/null)" 2>/dev/null || true; fi
  pkill -f "$ETC/usque.json" 2>/dev/null || true
  rm -f "$POOL_DIR/active" "$POOL_DIR"/ip.* "$POOL_DIR"/state.* "$POOL_DIR"/*.pid \
        "$DEST/run/usque.pid" "$DEST/run/guard.pid" 2>/dev/null || true
  return 0
}

cmd_activate() { # plugin hunts: switch active slot without a pool next cycle
  local slot="${1:-}"
  case "$slot" in
    w1|w2|w3|tor)
      port_open "$(slot_port "$slot")" || { plog "activate $slot: port closed"; echo "[err] $slot not listening" >&2; return 1; }
      set_state "$slot" free ;;
    freeproxy)
      [ -s "$POOL_DIR/freeproxy" ] || { plog "activate freeproxy: no proxy file"; echo "[err] no free proxy configured" >&2; return 1; } ;;
    *) echo "[err] unknown slot ${slot:-}" >&2; return 1 ;;
  esac
  set_active "$slot"
  plog "activate: $slot"
  echo "[ok] active: $slot"
}

cmd_status() {
  local cur s st ip pid alive
  cur="$(get_active)"
  echo "active: ${cur:-none}"
  if [ -f "$POOL_DIR/router.pid" ]; then
    pid="$(cat "$POOL_DIR/router.pid" 2>/dev/null)"
    if kill -0 "$pid" 2>/dev/null; then echo "router: pid $pid port $POOL_PORT (listening)"; else echo "router: pid $pid (dead)"; fi
  else
    echo "router: not running"
  fi
  for s in $ALL_SLOTS; do
    st="$(get_state "$s")"
    ip="$(cat "$POOL_DIR/ip.$s" 2>/dev/null | tr -d '[:space:]')"
    pid=""
    [ -f "$POOL_DIR/$s.pid" ] && pid="$(cat "$POOL_DIR/$s.pid" 2>/dev/null | tr -d '[:space:]')"
    alive="stopped"
    if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then alive="pid $pid"; fi
    port_open "$(slot_port "$s")" && alive="$alive, port $(slot_port "$s") open"
    echo "$s: state=${st:-unknown} ip=${ip:-?} $alive"
  done
  local tn=0 bn=0 now
  now="$(date -u +%s)"
  [ -f "$TURBO_JSON" ] && tn="$(grep -o '"[0-9a-f]\{16\}":' "$TURBO_JSON" 2>/dev/null | wc -l | tr -d ' ')"
  [ -f "$BURNT_FILE" ] && bn="$(awk -v now="$now" '$2 + 0 > now { c++ } END { print c + 0 }' "$BURNT_FILE" 2>/dev/null)"
  echo "turbo: shared_entries=${tn:-0} local_burnt=${bn:-0}"
}

case "${1:-}" in
  start) cmd_start ;;
  stop) cmd_stop ;;
  status) cmd_status ;;
  activate) cmd_activate "${2:-}" ;;
  next) cmd_next ;;
  tick) cmd_tick ;;
  refill-one) cmd_refill_one "${2:-}" ;;
  *) echo "usage: pool.sh start|stop|status|activate <slot>|next|tick|refill-one <slot>" >&2; exit 2 ;;
esac
