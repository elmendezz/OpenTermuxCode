#!/usr/bin/env bash
# OpenTermuxCode: rotate the WARP exit (/64) and report the new egress IP.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"

egress_ip() {
  curl -sS --noproxy '' -m 12 -x "$PROXY" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null \
    | sed -n 's/^ip=//p' | head -n1
}

BEFORE="$(egress_ip || true)"
[ -n "$BEFORE" ] && echo "[i] $(t wh_before "$BEFORE")"
echo "[..] $(t wh_rotating)"

if ! ouc_backend_recycle "$DEST" "$PROXY"; then
  echo "[err] $(t wh_recycle_fail)"
  exit 1
fi

sleep 2
i=0
AFTER=""
OK=0
while [ "$i" -lt 70 ]; do
  if ouc_backend_healthy "$PROXY"; then
    AFTER="$(egress_ip || true)"
    if [ -n "$AFTER" ] && [ "$AFTER" != "$BEFORE" ]; then
      OK=1
      break
    fi
  fi
  sleep 1
  i=$((i+1))
done

if [ "$OK" = 1 ]; then
  echo "[ok] $(t wh_ok "${BEFORE:-?}" "$AFTER")"
  exit 0
fi
if ! ouc_backend_healthy "$PROXY"; then
  echo "[err] $(t wh_down)"
  exit 1
fi
echo "[err] $(t wh_nochange "${AFTER:-${BEFORE:-?}}")"
exit 1
