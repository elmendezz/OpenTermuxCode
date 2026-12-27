#!/usr/bin/env bash
# OpenTermuxCode shim (runtime lane): resolves the real OpenCode binary and
# runs it behind the local WARP proxy when the tunnel is healthy; otherwise
# runs it direct and heals the tunnel in the background.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
NO_PROXY_LIST="localhost,127.0.0.1,::1,api.github.com,github.com,raw.githubusercontent.com,objects.githubusercontent.com,codeload.github.com,registry.npmjs.org,registry.npmjs.com,npmjs.org,pypi.org,files.pythonhosted.org,proxy.golang.org,sum.golang.org,deb.debian.org,packages.termux.dev,termux.dev,googleapis.com,gstatic.com"

REAL="$(otc_find_real_opencode 2>/dev/null || true)"
if [ -z "$REAL" ]; then
  echo "[err] $(t ln_missing)" >&2
  echo "       $(t ln_missing_hint "$DEST")" >&2
  exit 127
fi

if [ -f "$DEST/.no-warp" ]; then
  [ -t 2 ] && echo "[i] $(t ln_direct_nowarp)" >&2
  unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NODE_USE_ENV_PROXY
elif ouc_backend_healthy "$PROXY"; then
  export HTTPS_PROXY="$PROXY" HTTP_PROXY="$PROXY" ALL_PROXY="$PROXY"
  export https_proxy="$PROXY" http_proxy="$PROXY" all_proxy="$PROXY"
  # Node's fetch/http ignore *_PROXY unless this is set (OpenCode is a Node app).
  export NODE_USE_ENV_PROXY=1
else
  [ -t 2 ] && echo "[warn] $(t ln_down)" >&2
  unset HTTP_PROXY HTTPS_PROXY ALL_PROXY http_proxy https_proxy all_proxy NODE_USE_ENV_PROXY
  # heal once in the background; the lock dir prevents request storms
  if mkdir "$DEST/run/lane-heal.lock" 2>/dev/null; then
    nohup bash -c 'D="$1"; echo $$ > "$D/run/lane-heal.lock/pid"; bash "$D/scripts/warp-start.sh" >> "$D/logs/lane-heal.log" 2>&1; rm -rf "$D/run/lane-heal.lock"' _ "$DEST" >/dev/null 2>&1 &
  fi
fi

export NO_PROXY="$NO_PROXY_LIST"
export no_proxy="$NO_PROXY_LIST"

exec "$REAL" "$@"
