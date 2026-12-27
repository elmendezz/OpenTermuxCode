#!/usr/bin/env bash
# otc-hop turbo: use openhop.cfd's shared burnt-exit list (same protocol as
# openhop's turbo.py). Entries are hashes only:
#   sha256("openhop-turbo:<UTCday>:<canon>")[:16]   canon = IPv4 itself or IPv6 /64
# so candidates are checked by hashing them (today's day, plus yesterday's
# before the 01:05 UTC reset) — see burnt_contains() in pool.sh.
#   sync [force]      GET  /api/turbo/list?since=<next>  (through the router exit)
#   report <w|t> <ip> POST /api/turbo/hit                 (through that exit, before hopping)
# Cadence/backoff mirror openhop: ask at most every 90 min (MIN_ASK_GAP 15 min),
# failures back off 5 min doubling to 2 h. OUC_TURBO=0 disables everything.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
POOL_DIR="$DEST/run/pool"
LOGS="$DEST/logs"
POOL_LOG="$LOGS/pool.log"
TURBO_JSON="$POOL_DIR/turbo.json"
TSTATE="$POOL_DIR/turbo.state" # key=value: next last_ask last_ok retry_at fails inst
TURBO_URL="${OUC_TURBO_URL:-https://openhop.cfd}"
POOL_PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
MIN_ASK_GAP=900
SYNC_EVERY=5400
BACKOFF_FIRST=300
BACKOFF_MAX=7200
CODE=0

plog() { printf '[%s] turbo: %s\n' "$(date '+%F %T')" "$*" >> "$POOL_LOG" 2>/dev/null; }
[ "${OUC_TURBO:-1}" = 1 ] || exit 0
mkdir -p "$POOL_DIR" "$LOGS" 2>/dev/null || true

if command -v flock >/dev/null 2>&1; then
  exec 9>>"$POOL_DIR/turbo.lock"
  flock -n 9 || exit 0
fi

state_get() { sed -n "s/^$1=//p" "$TSTATE" 2>/dev/null | head -n1; }
state_set() { # key value (upsert)
  local k="$1" v="$2" tmp="$TSTATE.tmp.$$"
  grep -v "^$k=" "$TSTATE" 2>/dev/null > "$tmp" || true
  printf '%s=%s\n' "$k" "$v" >> "$tmp"
  mv -f "$tmp" "$TSTATE"
}

canon() { # ip -> IPv4 itself, or IPv6 first 4 hextets + ::/64 (mirror pool.sh)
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
      }' ;;
    *) printf '%s\n' "$ip" ;;
  esac
}

fetch() { # method path bodyfile [json-body] -> body in bodyfile; CODE = HTTP status (0 = no answer)
  # (body goes to a file because callers run us in the current shell; using
  #  $(fetch ...) would lose CODE in the subshell)
  local method="$1" path="$2" bodyfile="$3" body="${4:-}" raw="$3.raw" code
  local args=(-sS -q -m 8 -A "otc-hop/1.0" -X "$method")
  [ -n "$body" ] && args+=(-H "Content-Type: application/json" --data-binary "$body")
  curl "${args[@]}" --noproxy '' -x "$POOL_PROXY" -w '\n%{http_code}' "$TURBO_URL$path" > "$raw" 2>/dev/null || true
  code="$(tail -n 1 "$raw" 2>/dev/null)"
  if [ "${#code}" != 3 ]; then # router unreachable: direct once
    curl "${args[@]}" --noproxy '*' -w '\n%{http_code}' "$TURBO_URL$path" > "$raw" 2>/dev/null || true
    code="$(tail -n 1 "$raw" 2>/dev/null)"
  fi
  case "$code" in [0-9][0-9][0-9]) CODE="$code" ;; *) CODE=0 ;; esac
  sed '$d' "$raw" > "$bodyfile" 2>/dev/null || : > "$bodyfile"
  rm -f "$raw"
}

is_ok() { printf '%s' "$1" | grep -q '"ok"[[:space:]]*:[[:space:]]*true'; }

merge_body() { # body-file -> prints "<next> <total> <entries>"
  python3 - "$TURBO_JSON" "$1" <<'PY'
import json, os, sys, time, datetime
path, bodyfile = sys.argv[1], sys.argv[2]
try:
    body = json.load(open(bodyfile))
except Exception:
    sys.exit(1)
try:
    st = json.load(open(path))
except Exception:
    st = {"entries": {}}
if body.get("full"):
    st["entries"] = {}
for row in body.get("entries") or []:
    try:
        h, day, m, at = row[0], str(row[1]), str(row[2]), int(row[3])
    except Exception:
        continue
    if isinstance(h, str) and len(h) == 16:
        st["entries"][h] = [day, m, at]
def exp(day):
    try:
        d = datetime.datetime.strptime(day, "%Y-%m-%d").replace(tzinfo=datetime.timezone.utc)
    except Exception:
        return 0
    return d.timestamp() + 86400 + 3900
now = time.time()
st["entries"] = {h: e for h, e in st["entries"].items()
                 if isinstance(e, list) and e and exp(str(e[0])) > now}
st["next"] = int(body.get("next") or st.get("next") or 0)
st["total"] = int(body.get("total") or len(st["entries"]))
st["synced"] = now
tmp = path + ".tmp"
json.dump(st, open(tmp, "w"), separators=(",", ":"))
os.replace(tmp, path)
print(st["next"], st["total"], len(st["entries"]))
PY
}

failed() { # why -> count failure, set retry_at with doubling backoff (+jitter)
  local why="$1" now fails bo i=1
  now="$(date -u +%s)"
  fails=$(( ${fails:-0} + 1 ))
  fails=$(( $(state_get fails || echo 0) + 1 ))
  bo="$BACKOFF_FIRST"
  while [ "$i" -lt "$fails" ] && [ "$bo" -lt "$BACKOFF_MAX" ]; do bo=$((bo * 2)); i=$((i + 1)); done
  [ "$bo" -gt "$BACKOFF_MAX" ] && bo="$BACKOFF_MAX"
  bo=$((bo + RANDOM % 60))
  state_set fails "$fails"
  state_set retry_at $((now + bo))
  state_set last_ask "$now"
  plog "$why; backing off ${bo}s"
}

due() { # 0 = may ask the list now (cadence + min gap + backoff)
  local now last_ask last_ok retry_at
  now="$(date -u +%s)"
  retry_at="$(state_get retry_at)"; [ "$now" -ge "${retry_at:-0}" ] || return 1
  last_ask="$(state_get last_ask)"; [ $((now - ${last_ask:-0})) -ge "$MIN_ASK_GAP" ] || return 1
  last_ok="$(state_get last_ok)"
  if [ -s "$TURBO_JSON" ] && [ -n "$last_ok" ] && [ $((now - last_ok)) -lt "$SYNC_EVERY" ]; then
    return 1
  fi
  return 0
}

succeeded() { # body-file — merge + clear failure state
  local now nx tot len
  now="$(date -u +%s)"
  set -- $(merge_body "$1") || return 1
  nx="${1:-0}"; tot="${2:-0}"; len="${3:-0}"
  state_set next "$nx"
  state_set last_ok "$now"
  state_set last_ask "$now"
  state_set fails 0
  state_set retry_at 0
  plog "synced (entries=$len total=$tot next=$nx)"
}

cmd_sync() {
  local force="${1:-}" now since body tmp
  now="$(date -u +%s)"
  if [ "$force" = force ]; then
    local retry_at; retry_at="$(state_get retry_at)"
    [ "$now" -ge "${retry_at:-0}" ] || { plog "sync skipped (backing off)"; return 0; }
  else
    due || return 0
  fi
  state_set last_ask "$now"
  since="$(state_get next)"; since="${since:-0}"
  [ -s "$TURBO_JSON" ] || since=0
  tmp="$POOL_DIR/turbo-body.tmp.$$"
  fetch GET "/api/turbo/list?since=$since" "$tmp"
  body="$(cat "$tmp" 2>/dev/null)"
  if [ "$CODE" = 200 ] && is_ok "$body"; then
    succeeded "$tmp" || failed "sync merge"
  else
    failed "sync failed (http $CODE)"
  fi
  rm -f "$tmp"
}

cmd_report() { # mode(w|t) ip — tell openhop.cfd this exit is used up (before hopping)
  local mode="$1" ip="$2" now retry_at inst c day expect since body tmp
  case "$mode" in w|t) ;; *) return 0 ;; esac
  now="$(date -u +%s)"
  retry_at="$(state_get retry_at)"; [ "$now" -ge "${retry_at:-0}" ] || return 0
  inst="$(state_get inst)"
  if [ "${#inst}" != 32 ]; then
    inst="$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n')"
    state_set inst "$inst"
  fi
  c="$(canon "$ip")"; [ -n "$c" ] || return 0
  day="$(date -u +%Y-%m-%d)"
  expect="$(printf 'openhop-turbo:%s:%s' "$day" "$c" | sha256sum | cut -c1-16)"
  since="$(state_get next)"; since="${since:-0}"
  [ -s "$TURBO_JSON" ] || since=0
  tmp="$POOL_DIR/turbo-body.tmp.$$"
  fetch POST /api/turbo/hit "$tmp" "{\"mode\":\"$mode\",\"inst\":\"$inst\",\"expect\":\"$expect\",\"at\":$((now * 1000)),\"since\":$since}"
  body="$(cat "$tmp" 2>/dev/null)"
  if [ "$CODE" = 200 ] && is_ok "$body"; then
    succeeded "$tmp" >/dev/null 2>&1 || true
    plog "reported $c ($mode)"
  else
    failed "report failed (http $CODE)"
  fi
  rm -f "$tmp"
}

case "${1:-}" in
  sync) cmd_sync "${2:-}" ;;
  report) cmd_report "${2:-}" "${3:-}" ;;
  *) echo "usage: turbo-sync.sh sync [force] | report <w|t> <ip>" >&2; exit 2 ;;
esac
