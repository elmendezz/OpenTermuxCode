#!/usr/bin/env bash
# OpenTermuxCode installer — OpenCode + rootless WARP lane for Termux / Linux / macOS.
# Usage: bash install.sh [--lang es|en] [--backend usque|minimal] [--no-opencode] [--no-tunnel]
set -u

SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
SRC="$(cd "$(dirname "$SELF")" && pwd)"
DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
export OUC_WARP_DEST="$DEST"

NO_OPENCODE=0
NO_TUNNEL=0
BACKEND_ARG=""
LANG_ARG=""
for arg in "$@"; do
  case "$arg" in
    --no-opencode) NO_OPENCODE=1 ;;
    --no-tunnel) NO_TUNNEL=1 ;;
    --backend=*) BACKEND_ARG="${arg#--backend=}" ;;
    --lang=*) LANG_ARG="${arg#--lang=}" ;;
    -h|--help) HELP=1 ;;
    *) echo "Unknown option: $arg (try --help)" >&2; exit 2 ;;
  esac
done

# --- language: --lang > OTC_LANG > $DEST/lang > interactive (TTY) > LANG -----
if [ -n "$LANG_ARG" ]; then
  case "$LANG_ARG" in es|en) export OTC_LANG="$LANG_ARG" ;; *) echo "Invalid --lang: $LANG_ARG (es|en)" >&2; exit 2 ;; esac
fi
if [ -z "${OTC_LANG:-}" ] && [ ! -s "$DEST/lang" ] && [ -t 0 ] && [ -t 1 ]; then
  printf 'Choose language / Elige el idioma:  [1] Español  [2] English: '
  read -r _l || _l=""
  case "$_l" in 1) export OTC_LANG=es ;; 2) export OTC_LANG=en ;; esac
fi

# shellcheck source=/dev/null
. "$SRC/scripts/i18n.sh"

if [ "${HELP:-0}" = 1 ]; then t help_usage; exit 0; fi

if [ -n "$BACKEND_ARG" ]; then
  case "$BACKEND_ARG" in
    usque|minimal) export OUC_WARP_BACKEND="$BACKEND_ARG" ;;
    *) t backend_bad "$BACKEND_ARG"; exit 1 ;;
  esac
fi

# shellcheck source=/dev/null
. "$SRC/scripts/platform.sh"

mkdir -p "$DEST" 2>/dev/null || true
otc_save_lang "$OTC_LANG"

echo
echo "  ================================================"
echo "   OpenTermuxCode"
echo "   $(t banner_tag)"
echo "  ================================================"

# --- platform / backend support ---------------------------------------------
SUPPORTED=0
if otc_supported_here; then
  SUPPORTED=1
else
  ALT="usque"; [ "$OUC_WARP_BACKEND" = usque ] && ALT="minimal"
  if ( export OUC_WARP_BACKEND="$ALT"; . "$SRC/scripts/platform.sh"; otc_supported_here ); then
    if [ -n "$BACKEND_ARG" ]; then
      t backend_none "$OUC_WARP_BACKEND" "$OUC_OS" "$OUC_ARCH"
      exit 1
    fi
    t backend_auto "$OUC_WARP_BACKEND" "$OUC_OS" "$OUC_ARCH" "$ALT"
    export OUC_WARP_BACKEND="$ALT"
    . "$SRC/scripts/platform.sh"
    SUPPORTED=1
  else
    t not_supported "$OUC_OS" "$OUC_ARCH" "$OUC_WARP_BACKEND"
    t using_direct
  fi
fi

# --- 1/6 Environment ----------------------------------------------------------
echo
echo "== $(t step1) =="
t plat_info "$OUC_OS" "$OUC_ARCH" "$OUC_WARP_BACKEND" "$DEST"
if [ "$OUC_OS" = android ] && command -v pkg >/dev/null 2>&1; then
  PKGS="ca-certificates curl unzip proot python3 procps tor"
  if [ "$OUC_ARCH" = armv7 ]; then PKGS="$PKGS ripgrep"; fi
  echo "[..] $(t pkg_install "$PKGS")"
  pkg update -y >/dev/null 2>&1 || true
  if ! otc_apt_healthy; then
    echo "[..] $(t pkg_repair)"
    otc_apt_repair >/dev/null 2>&1 || true
  fi
  if ! otc_termux_pkgs $PKGS; then
    echo "[warn] $(t pkg_failed)"
  fi
  if [ "$OUC_ARCH" = armv7 ] && ! node --experimental-ffi -e "" >/dev/null 2>&1; then
    echo "[..] $(t oc_node_upgrade)"
    if ! otc_termux_pkgs nodejs; then
      echo "[..] $(t pkg_node_replace)"
      otc_termux_pkgs nodejs nodejs-lts- || true
    fi
  fi
fi
if ! command -v curl >/dev/null 2>&1; then
  if [ "$OUC_OS" = android ]; then echo "[err] $(t no_curl)"; else echo "[err] $(t no_curl_non)"; fi
  exit 1
fi

# --- 2/6 Runtime files --------------------------------------------------------
echo
echo "== $(t step2) =="
mkdir -p "$DEST/bin" "$DEST/scripts" "$DEST/etc" "$DEST/logs" "$DEST/run" "$DEST/guard" "$DEST/plugin"
t copy_files "$DEST"
cp "$SRC"/scripts/*.sh "$DEST/scripts/"
cp "$SRC/scripts/config-util.py" "$DEST/scripts/config-util.py"
cp "$SRC/scripts/pool-router.mjs" "$DEST/scripts/pool-router.mjs"
[ -f "$SRC/AGENTS.md" ] && cp "$SRC/AGENTS.md" "$DEST/AGENTS.md"
cp "$SRC/uninstall.sh" "$DEST/uninstall.sh"
cp "$SRC/bin/opencode-shim" "$DEST/bin/opencode-shim"
rm -rf "$DEST/plugin/opencode-warp-retry"
cp -R "$SRC/plugin/opencode-warp-retry" "$DEST/plugin/opencode-warp-retry"
chmod 700 "$DEST/scripts"/*.sh "$DEST/bin/opencode-shim" "$DEST/uninstall.sh" 2>/dev/null || true
chmod 755 "$DEST/scripts/pool-router.mjs" 2>/dev/null || true
printf '%s\n' "$OUC_WARP_BACKEND" > "$DEST/backend"
otc_save_lang "$OTC_LANG"

if [ "$OUC_OS" = android ]; then
  if [ -s "${PREFIX:-}/etc/resolv.conf" ]; then
    cp "${PREFIX}/etc/resolv.conf" "$DEST/etc/resolv.conf"
  else
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > "$DEST/etc/resolv.conf"
  fi
  printf '127.0.0.1 localhost\n' > "$DEST/etc/hosts"
fi

BIN="$DEST/bin/$OUC_BIN_NAME"
if [ "$SUPPORTED" = 1 ]; then
  echo "[..] $(t binary_dl "$OUC_BIN_NAME" "$(ouc_asset_name)")"
  ouc_ensure_binary "$SRC" "$BIN"
  rc=$?
  if [ "$rc" = 0 ]; then
    rm -f "$DEST/.no-warp"
    echo "[ok] $(t binary_ok "$OUC_BIN_NAME" "$(ouc_bin_version "$BIN" 2>/dev/null || echo '?')")"
  else
    if [ "$rc" -ge 1 ] && [ "$rc" -le 5 ]; then REASON="$(t "binerr$rc")"; else REASON="rc=$rc"; fi
    echo "[err] $(t binary_fail "$OUC_BIN_NAME" "$REASON")"
    echo "[i] $(t binary_direct)"
    touch "$DEST/.no-warp"
  fi
else
  touch "$DEST/.no-warp"
fi

CONF="$(ouc_config_path "$DEST")"
if [ "$OUC_WARP_BACKEND" = usque ]; then
  rm -f "$DEST/config.json"
else
  if [ ! -f "$CONF" ]; then
    PORT="$(ouc_proxy_port "${OUC_WARP_PROXY:-http://127.0.0.1:8789}")"
    cat > "$CONF" <<EOF
{
  "listen": "127.0.0.1:$PORT",
  "pool_size": 2,
  "stack": "ipv6",
  "log_path": "$DEST/logs/warp-minimal.log"
}
EOF
    echo "[ok] $(t config_written "$CONF")"
  fi
fi

# --- 3/6 OpenCode -------------------------------------------------------------
echo
echo "== $(t step3) =="
if [ "$NO_OPENCODE" != 1 ]; then
  bash "$DEST/scripts/install-opencode.sh" || true
fi
REAL="$(otc_find_real_opencode 2>/dev/null || true)"
if [ -n "$REAL" ]; then
  RVER="$("$REAL" --version 2>/dev/null | head -n1)"
  echo "[ok] $(t opencode_found "$REAL" "${RVER:-?}")"
else
  echo "[warn] $(t opencode_missing "$DEST")"
fi

# --- 4/6 WARP tunnel ----------------------------------------------------------
echo
echo "== $(t step4) =="
if [ "$NO_TUNNEL" != 1 ] && [ ! -f "$DEST/.no-warp" ]; then
  echo "[..] $(t tunnel_stopping)"
  bash "$DEST/scripts/warp-stop.sh" >/dev/null 2>&1 || true
  echo "[..] $(t tunnel_start)"
  if bash "$DEST/scripts/warp-start.sh"; then
    echo "[ok] $(t tunnel_ok "$OUC_WARP_BACKEND")"
  else
    sleep 3
    if bash "$DEST/scripts/warp-start.sh"; then
      echo "[ok] $(t tunnel_ok "$OUC_WARP_BACKEND")"
    else
      echo "[warn] $(t tunnel_fail)"
    fi
  fi
fi

# --- Termux:Boot auto-start ---------------------------------------------------
if [ "$OUC_OS" = android ]; then
  BOOT_DIR="$HOME/.termux/boot"
  BOOT_SH="$BOOT_DIR/opentermuxcode.sh"
  mkdir -p "$BOOT_DIR" 2>/dev/null || true
  cat > "$BOOT_SH" <<EOF
#!${PREFIX:-/data/data/com.termux/files/usr}/bin/bash
export OUC_WARP_DEST="$DEST"
export PATH="$HOME/.local/bin:\$PATH"
(command -v termux-wake-lock >/dev/null 2>&1 && termux-wake-lock) >/dev/null 2>&1 || true
(
  mkdir -p "$DEST/logs" 2>/dev/null || true
  echo "=== boot \$(date)"
  # Wait up to ~120s for network (Wi-Fi may still be coming up at boot).
  i=0
  while [ "\$i" -lt 60 ]; do
    curl -s --noproxy '*' -m 3 -o /dev/null https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null && break
    sleep 2
    i=\$((i+1))
  done
  bash "$DEST/scripts/warp-start.sh"
  # OpenCode server (fail-closed via lane.sh: WARP proxy + TLS cipher order).
  OC_MENU_SKIP=1 "\$HOME/.local/bin/opencode" service start
) >> "$DEST/logs/boot.log" 2>&1 < /dev/null &
EOF
  chmod 700 "$BOOT_SH" 2>/dev/null || true
  if [ -f "$BOOT_SH" ]; then
    echo "[ok] $(t boot_installed "$BOOT_SH")"
    echo "[i] $(t boot_guide)"
  else
    echo "[warn] $(t boot_fail "$BOOT_SH")"
  fi
fi

# --- 5/6 Launchers & PATH -----------------------------------------------------
echo
echo "== $(t step5) =="
LBIN="$HOME/.local/bin"
mkdir -p "$LBIN"
if [ -e "$LBIN/opencode" ] && ! head -c 400 "$LBIN/opencode" 2>/dev/null | grep -q 'OpenTermuxCode shim'; then
  BK="$LBIN/opencode.bak.$(date +%Y%m%d%H%M%S)"
  if mv "$LBIN/opencode" "$BK" 2>/dev/null; then echo "[i] $(t launcher_backup "$BK")"; fi
fi
cp "$DEST/bin/opencode-shim" "$LBIN/opencode"
chmod 700 "$LBIN/opencode" 2>/dev/null || true

link_bin() {
  local name="$1" target="$2"
  rm -f "$LBIN/$name"
  if ! ln -s "$target" "$LBIN/$name" 2>/dev/null; then
    printf '#!/usr/bin/env bash\nexec bash "%s" "$@"\n' "$target" > "$LBIN/$name"
    chmod 700 "$LBIN/$name" 2>/dev/null || true
  fi
}
link_bin otc "$DEST/scripts/menu.sh"
link_bin oc "$DEST/scripts/menu.sh"
link_bin otc-hop "$DEST/scripts/warp-hop.sh"
link_bin otc-doctor "$DEST/scripts/warp-doctor.sh"
link_bin otc-start "$DEST/scripts/warp-start.sh"
link_bin otc-stop "$DEST/scripts/warp-stop.sh"
link_bin otc-upgrade "$DEST/scripts/warp-upgrade.sh"
link_bin otc-lang "$DEST/scripts/lang.sh"
link_bin otc-uninstall "$DEST/uninstall.sh"
echo "[ok] $(t launcher_ok "$LBIN")"

for prof in "$HOME/.bashrc" "$HOME/.profile"; do
  [ -f "$prof" ] || touch "$prof" 2>/dev/null || continue
  if ! grep -qs '# OpenTermuxCode PATH' "$prof"; then
    printf '\n# OpenTermuxCode PATH\nexport PATH="$HOME/.local/bin:$PATH"\n' >> "$prof"
  fi
done
if command -v fish >/dev/null 2>&1 || [ -d "$HOME/.config/fish" ]; then
  mkdir -p "$HOME/.config/fish/conf.d" 2>/dev/null || true
  cat > "$HOME/.config/fish/conf.d/opentermuxcode.fish" <<'EOF' 2>/dev/null || true
# OpenTermuxCode PATH
if test -d "$HOME/.local/bin"; and not contains "$HOME/.local/bin" $PATH
    set -gx PATH "$HOME/.local/bin" $PATH
end
EOF
fi
echo "[ok] $(t path_ok)"
export PATH="$LBIN:$PATH"

# --- 6/6 Retry plugin ---------------------------------------------------------
echo
echo "== $(t step6) =="
PLUGIN_DIR="$HOME/.config/opencode/plugins/opencode-warp-retry"
mkdir -p "$HOME/.config/opencode/plugins"
rm -rf "$PLUGIN_DIR"
cp -R "$DEST/plugin/opencode-warp-retry" "$PLUGIN_DIR"
echo "[ok] $(t plugin_installed "$PLUGIN_DIR")"

CFG=""
for c in "$HOME/.config/opencode/opencode.json" "$HOME/.config/opencode/opencode.jsonc"; do
  if [ -f "$c" ]; then CFG="$c"; break; fi
done
[ -n "$CFG" ] || CFG="$HOME/.config/opencode/opencode.json"
PROXY_URL="http://127.0.0.1:$(ouc_proxy_port "${OUC_WARP_PROXY:-http://127.0.0.1:8789}")"
if command -v python3 >/dev/null 2>&1; then
  OUT="$(python3 "$DEST/scripts/config-util.py" v2-add "$CFG" "$PLUGIN_DIR" "$PROXY_URL" "bash $DEST/scripts/recycle.sh" 2>&1 || true)"
  case "$OUT" in
    changed*|unchanged) echo "[ok] $(t plugin_configured "$CFG")" ;;
    *) echo "[warn] $(t plugin_config_fail "$CFG")"; echo "       $OUT" ;;
  esac
else
  echo "[warn] $(t plugin_config_missing "$CFG")"
fi

# --- Managed AGENTS.md block (Termux-only agent rules) -------------------------
if [ "$OUC_OS" = android ] && [ -s "$DEST/AGENTS.md" ]; then
  AG="$HOME/.config/opencode/AGENTS.md"
  mkdir -p "$HOME/.config/opencode" 2>/dev/null || true
  TMPA="$AG.otc.$$"
  if [ -f "$AG" ]; then
    awk '
      /^<!-- opentermuxcode -->$/ { skip = 1; next }
      /^<!-- \/opentermuxcode -->$/ { skip = 0; next }
      skip == 0 { print }
    ' "$AG" > "$TMPA" 2>/dev/null || : > "$TMPA"
  else
    : > "$TMPA"
  fi
  {
    [ -s "$TMPA" ] && printf '\n'
    printf '<!-- opentermuxcode -->\n'
    cat "$DEST/AGENTS.md"
    printf '\n<!-- /opentermuxcode -->\n'
  } >> "$TMPA"
  mv "$TMPA" "$AG"
  echo "[ok] AGENTS.md rules: $AG"
fi

echo
echo "  ================================================"
echo "   $(t ready_title)"
echo "   $(t plat_info "$OUC_OS" "$OUC_ARCH" "$OUC_WARP_BACKEND" "$DEST")"
echo "   $(t ready_run)"
echo "   $(t ready_reload)"
echo "   $(t ready_lang "$OTC_LANG")"
echo "  ================================================"

if [ -n "${OTC_SRC_TMP:-}" ]; then
  case "$OTC_SRC_TMP" in */otc-install.*) rm -rf "$OTC_SRC_TMP" 2>/dev/null || true ;; esac
fi
exit 0
