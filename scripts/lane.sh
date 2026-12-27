#!/usr/bin/env bash
# OpenTermuxCode shim (runtime lane): resolves the real OpenCode binary and
# runs it strictly behind the local WARP proxy (fail-closed). If the tunnel is
# down, OpenCode requests fail and the tunnel heals in the background; it
# never falls back to a direct connection.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
# Only loopback bypasses the proxy; every external host (API, models.dev, npm,
# GitHub, ...) must go through WARP.
NO_PROXY_LIST="localhost,127.0.0.1,::1,0.0.0.0"

REAL="$(otc_find_real_opencode 2>/dev/null || true)"
if [ -z "$REAL" ]; then
  echo "[err] $(t ln_missing)" >&2
  echo "       $(t ln_missing_hint "$DEST")" >&2
  exit 127
fi

# Self-heal the armv7 web UI archive if the installed copy is empty.
otc_ensure_app_archive >&2 || true

export HTTPS_PROXY="$PROXY" HTTP_PROXY="$PROXY" ALL_PROXY="$PROXY"
export https_proxy="$PROXY" http_proxy="$PROXY" all_proxy="$PROXY"
# Node's fetch/http ignore *_PROXY unless this is set (OpenCode is a Node app).
export NODE_USE_ENV_PROXY=1
if ! ouc_proxy_ready "$PROXY"; then
  [ -t 2 ] && echo "[warn] $(t ln_down)" >&2
  # Tunnel down: stay on the dead proxy (fail-closed, no direct fallback) and
  # heal once in the background; the lock dir prevents request storms.
  if mkdir "$DEST/run/lane-heal.lock" 2>/dev/null; then
    nohup bash -c 'D="$1"; echo $$ > "$D/run/lane-heal.lock/pid"; bash "$D/scripts/warp-start.sh" >> "$D/logs/lane-heal.log" 2>&1; rm -rf "$D/run/lane-heal.lock"' _ "$DEST" >/dev/null 2>&1 &
  fi
fi

export NO_PROXY="$NO_PROXY_LIST"
export no_proxy="$NO_PROXY_LIST"

# OpenCode's free-model gateway fingerprints the TLS ClientHello order and
# rejects Node's default cipher order with 429 FreeUsageLimitError while Bun's
# order passes (OpenCode ships as a Bun binary upstream). Make Node present the
# same order. Ignored by Bun/native builds and by older Node; the Node launcher
# on armv7 accepts NODE_OPTIONS.
# Skip if an outer OTC invocation already added it (nested shims would otherwise
# repeat the flag in NODE_OPTIONS).
case "${NODE_OPTIONS:-}" in
  *--tls-cipher-list=*) ;;
  *) export NODE_OPTIONS="${NODE_OPTIONS:+$NODE_OPTIONS }--tls-cipher-list=TLS_AES_128_GCM_SHA256:TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:ECDHE-ECDSA-AES128-GCM-SHA256:ECDHE-RSA-AES128-GCM-SHA256:ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-RSA-AES256-GCM-SHA384:ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-CHACHA20-POLY1305:ECDHE-ECDSA-AES128-SHA:ECDHE-RSA-AES128-SHA:ECDHE-ECDSA-AES256-SHA:ECDHE-RSA-AES256-SHA:AES128-GCM-SHA256:AES256-GCM-SHA384:AES128-SHA:AES256-SHA" ;;
esac

exec "$REAL" "$@"
