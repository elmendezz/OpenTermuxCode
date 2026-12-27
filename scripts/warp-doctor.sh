#!/usr/bin/env bash
# OpenTermuxCode: diagnostics (platform, binary, daemon, tunnel, guard, plugin).
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
HERE="$(cd "$(dirname "$SELF")" && pwd)"
# shellcheck source=/dev/null
. "$HERE/i18n.sh"
# shellcheck source=/dev/null
. "$HERE/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
BIN="$DEST/bin/$OUC_BIN_NAME"
OK=0
FAIL=0
ok() { OK=$((OK + 1)); printf '  [%s] %s\n' "$(t doc_ok)" "$1"; }
bad() { FAIL=$((FAIL + 1)); printf '  [%s] %s\n' "$(t doc_fail)" "$1"; }
line() { printf '  %s\n' "$1"; }

echo "== $(t doc_title) =="
line "$(t doc_platform "$OUC_OS" "$OUC_ARCH" "$OUC_WARP_BACKEND")"

if [ "$OUC_USE_PROOT" = 1 ]; then
  if command -v proot >/dev/null 2>&1; then ok "$(t doc_proot "$(t doc_ok)")"; else bad "$(t doc_proot "$(t st_missing)")"; fi
fi

if [ -f "$DEST/.no-warp" ]; then line "$(t doc_nowarp "$(t doc_present)")"; else line "$(t doc_nowarp "$(t doc_absent)")"; fi

if [ -x "$BIN" ]; then
  ok "$(t doc_bin "$OUC_BIN_NAME" "$(t doc_ok)" "$(ouc_bin_version "$BIN" 2>/dev/null || echo '?')")"
else
  bad "$(t doc_bin "$OUC_BIN_NAME" "$(t st_missing)" "$BIN")"
fi

REAL="$(otc_find_real_opencode 2>/dev/null || true)"
if [ -n "$REAL" ]; then ok "$(t doc_opencode "$REAL")"; else bad "$(t doc_opencode "$(t st_missing)")"; fi

SHIM="$HOME/.local/bin/opencode"
if otc_is_our_shim "$SHIM"; then ok "$(t doc_shim "$(t doc_ok)")"; else bad "$(t doc_shim "$(t st_missing)")"; fi

if grep -qs '# OpenTermuxCode PATH' "$HOME/.bashrc" && grep -qs '# OpenTermuxCode PATH' "$HOME/.profile"; then
  ok "$(t doc_path "$(t doc_ok)")"
else
  bad "$(t doc_path "$(t st_missing)")"
fi

PID="$(pgrep -f "$BIN" 2>/dev/null | head -n1 || true)"
if [ -n "$PID" ]; then
  ok "$(t doc_daemon "$OUC_BIN_NAME" "$(t doc_ok)" "$PID")"
else
  bad "$(t doc_daemon "$OUC_BIN_NAME" "$(t st_off)" "-")"
fi

if ouc_backend_healthy "$PROXY"; then ok "$(t doc_health "$(t doc_ok)")"; else bad "$(t doc_health "$(t st_fail)")"; fi

TRACE="$(curl -sS --noproxy '' -m 12 -x "$PROXY" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null || true)"
IP="$(printf '%s\n' "$TRACE" | sed -n 's/^ip=//p' | head -n1)"
WARP="$(printf '%s\n' "$TRACE" | sed -n 's/^warp=//p' | head -n1)"
line "$(t doc_egress "${IP:-?}" "${WARP:-?}")"

if pgrep -f "$DEST/scripts/warp-guard.sh" >/dev/null 2>&1; then
  ok "$(t doc_guard "$(t st_on)")"
else
  bad "$(t doc_guard "$(t st_off)")"
fi

PLUGIN_DIR="$HOME/.config/opencode/plugins/opencode-warp-retry"
if [ -f "$PLUGIN_DIR/index.ts" ] || [ -d "$PLUGIN_DIR" ]; then
  ok "$(t doc_plugin "$(t st_on)")"
else
  bad "$(t doc_plugin "$(t st_missing)")"
fi

echo "== $(t doc_summary "$OK" "$FAIL") =="
echo "  $(t doc_tips)"
[ "$FAIL" -eq 0 ]
