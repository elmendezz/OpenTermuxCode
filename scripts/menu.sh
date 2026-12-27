#!/usr/bin/env bash
# OpenTermuxCode: interactive menu (bilingual es/en).
# Launch with `otc`, `oc`, or `opencode` with no arguments.
set -u

SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
export OUC_WARP_DEST="$DEST"
# shellcheck source=/dev/null
. "$DEST/scripts/i18n.sh"
# shellcheck source=/dev/null
. "$DEST/scripts/platform.sh"

PROXY="${OUC_WARP_PROXY:-http://127.0.0.1:8789}"
BIN="$DEST/bin/$OUC_BIN_NAME"
REAL="$(otc_find_real_opencode 2>/dev/null || true)"

pause() { printf '  '; t m_continue; read -r _ 2>/dev/null || true; }
is_up() { ouc_backend_healthy "$PROXY"; }
guard_up() { pgrep -f "$DEST/scripts/warp-guard.sh" >/dev/null 2>&1; }
yn() { case "${1:-}" in s|S|y|Y|si|sí|yes) return 0 ;; *) return 1 ;; esac; }

trace_val() {
  curl -sS --noproxy '' -m 10 -x "$PROXY" https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null \
    | sed -n "s/^$1=//p" | head -n1
}

plugin_ok() {
  [ -d "$HOME/.config/opencode/plugins/opencode-warp-retry" ] || return 1
  grep -qs 'opencode-warp-retry' "$HOME/.config/opencode/opencode.json" \
    "$HOME/.config/opencode/opencode.jsonc" 2>/dev/null
}

status_screen() {
  local ip warp real_ver
  echo
  echo "== $(t m_status_title) =="
  echo "  $(t m_st_backend "$OUC_WARP_BACKEND" "$OUC_OS/$OUC_ARCH")"
  echo "  $(t m_st_binver "$(ouc_bin_version "$BIN" 2>/dev/null || echo "$(t st_missing)")")"
  if is_up; then echo "  $(t m_st_daemon "$(t st_on)")"; else echo "  $(t m_st_daemon "$(t st_off)")"; fi
  if guard_up; then echo "  $(t m_st_guard "$(t st_on)")"; else echo "  $(t m_st_guard "$(t st_off)")"; fi
  ip="$(trace_val ip)"
  warp="$(trace_val warp)"
  echo "  $(t m_st_egress "ip=${ip:-?} warp=${warp:-?}")"
  if [ -n "$REAL" ]; then
    real_ver="$("$REAL" --version 2>/dev/null | head -n1)"
    echo "  $(t m_st_opencode "${real_ver:-?} · $REAL")"
  else
    echo "  $(t m_st_opencode "$(t st_missing)")"
  fi
  if plugin_ok; then
    echo "  $(t m_st_plugin "$(t m_st_plugin_on)")"
  else
    echo "  $(t m_st_plugin "$(t m_st_plugin_off)")"
  fi
  echo
  printf '%s\n' "$(t m_unlimited)" | sed 's/^/  /'
  echo
  pause
}

logs_menu() {
  local files names i n f
  files=(
    "$HOME/.local/share/opencode/log/opencode.log"
    "$DEST/logs/daemon.log"
    "$DEST/logs/$OUC_RUN_NAME.log"
    "$DEST/guard/guard.log"
    "$DEST/logs/retry-plugin.log"
    "$DEST/logs/lane-heal.log"
  )
  names=(opencode.log daemon.log "$OUC_RUN_NAME.log" guard.log retry-plugin.log lane-heal.log)
  while :; do
    echo
    echo "== $(t m_logs_title) =="
    for i in "${!files[@]}"; do
      printf '  %d) %s\n' "$((i + 1))" "${names[$i]}"
    done
    printf '  0) %s\n' "$(t m_logs_prompt | awk '{print $NF}')"
    printf '  %s: ' "$(t m_logs_prompt)"
    read -r n 2>/dev/null || return 0
    case "$n" in
      0) return 0 ;;
      ''|*[!0-9]*) continue ;;
    esac
    if [ "$n" -ge 1 ] && [ "$n" -le "${#files[@]}" ]; then
      f="${files[$((n - 1))]}"
      if [ -s "$f" ]; then
        tail -n 40 "$f"
      else
        echo "  $(t m_logs_missing "$f")"
      fi
      pause
    fi
  done
}

about_screen() {
  echo
  printf '%s\n' "$(t m_about)"
  echo
  local a
  printf '  %s ' "$(t m_update_ask "$OUC_BACKEND_VER")"
  read -r a 2>/dev/null || true
  if yn "$a"; then
    bash "$DEST/scripts/warp-upgrade.sh"
  fi
  pause
}

lang_screen() {
  local c
  echo
  echo "  $(t m_lang_title "$OTC_LANG")"
  printf '  %s: ' "$(t m_lang_prompt)"
  read -r c 2>/dev/null || return 0
  case "$c" in
    1) otc_save_lang es ;;
    2) otc_save_lang en ;;
    *) return 0 ;;
  esac
  # reload dictionary for the new language
  # shellcheck source=/dev/null
  . "$DEST/scripts/i18n.sh"
}

menu_loop() {
  local state choice a
  while :; do
    echo
    echo "  ================================================"
    echo "   OpenTermuxCode — $(t m_sub)"
    if is_up; then state="$(t st_on)"; else state="$(t st_off)"; fi
    echo "   $(t m_st_backend "$OUC_WARP_BACKEND" "$OUC_OS/$OUC_ARCH") · $(t m_st_daemon "$state")"
    echo "  ================================================"
    echo "   1) $(t m_item1)   — $(t m_hint1)"
    echo "   2) $(t m_item2)   — $(t m_hint2)"
    echo "   3) $(t m_item3)   — $(t m_hint3)"
    echo "   4) $(t m_item4)   — $(t m_hint4)"
    echo "   5) $(t m_item5)   — $(t m_hint5)"
    echo "   6) $(t m_item6)   — $(t m_hint6)"
    echo "   7) $(t m_item7)   — $(t m_hint7)"
    echo "   8) $(t m_item8)   — $(t m_hint8)"
    echo "   9) $(t m_item9)   — $(t m_hint9)"
    echo "   0) $(t m_item0)"
    printf '  %s: ' "$(t m_prompt)"
    read -r choice 2>/dev/null || { echo; break; }
    case "$choice" in
      1)
        echo "[..] $(t m_running)"
        OTC_MENU_SKIP=1 bash "$DEST/scripts/lane.sh"
        pause
        ;;
      2) status_screen ;;
      3) bash "$DEST/scripts/warp-start.sh"; pause ;;
      4) bash "$DEST/scripts/warp-hop.sh"; pause ;;
      5) bash "$DEST/scripts/warp-doctor.sh"; pause ;;
      6) logs_menu ;;
      7) lang_screen ;;
      8) about_screen ;;
      9)
        printf '  %s ' "$(t m_uninstall_confirm)"
        read -r a 2>/dev/null || a=""
        if yn "$a"; then
          bash "$DEST/uninstall.sh"
          exit 0
        fi
        echo "  $(t m_uninstall_cancel)"
        pause
        ;;
      0|q|Q|exit|salir) echo "  $(t m_bye)"; break ;;
      *) ;;
    esac
  done
}

menu_loop "$@"
