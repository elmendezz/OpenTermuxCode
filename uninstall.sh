#!/usr/bin/env bash
# OpenTermuxCode uninstaller: removes runtime, launchers, PATH block and plugin.
# OpenCode itself, its auth and sessions are kept.
set -u

DEST="${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"
SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"

# If we run from inside DEST, copy to a temp file first (we delete DEST below).
case "$SELF" in
  "$DEST"/*)
    TMP="${TMPDIR:-/tmp}/otc-uninstall.$$.sh"
    if cp "$SELF" "$TMP" 2>/dev/null; then
      OUC_WARP_DEST="$DEST" exec bash "$TMP" "$@"
    fi
    ;;
esac

HERE="$(cd "$(dirname "$SELF")" && pwd)"
if [ -r "$DEST/scripts/i18n.sh" ]; then
  # shellcheck source=/dev/null
  . "$DEST/scripts/i18n.sh"
elif [ -r "$HERE/scripts/i18n.sh" ]; then
  # shellcheck source=/dev/null
  . "$HERE/scripts/i18n.sh"
elif [ -r "$HERE/i18n.sh" ]; then
  # shellcheck source=/dev/null
  . "$HERE/i18n.sh"
else
  echo "Nothing to uninstall / Nada que desinstalar."
  exit 0
fi
if [ -r "$DEST/scripts/platform.sh" ]; then
  # shellcheck source=/dev/null
  . "$DEST/scripts/platform.sh"
fi

if [ ! -d "$DEST" ]; then
  echo "[i] $(t un_nothing "$DEST")"
  exit 0
fi

echo "[..] $(t un_title)"
if [ -x "$DEST/scripts/warp-stop.sh" ] || [ -f "$DEST/scripts/warp-stop.sh" ]; then
  bash "$DEST/scripts/warp-stop.sh" >/dev/null 2>&1 || true
fi

LBIN="$HOME/.local/bin"
if [ -f "$LBIN/opencode" ] && head -c 400 "$LBIN/opencode" 2>/dev/null | grep -q 'OpenTermuxCode shim'; then
  rm -f "$LBIN/opencode"
fi
rm -f "$LBIN/oc" "$LBIN/otc" "$LBIN/otc-hop" "$LBIN/otc-doctor" \
      "$LBIN/otc-start" "$LBIN/otc-stop" "$LBIN/otc-upgrade" "$LBIN/otc-lang" "$LBIN/otc-uninstall"

PLUGIN_DIR="$HOME/.config/opencode/plugins/opencode-warp-retry"
CFG=""
for c in "$HOME/.config/opencode/opencode.json" "$HOME/.config/opencode/opencode.jsonc"; do
  if [ -f "$c" ]; then CFG="$c"; break; fi
done
if [ -n "$CFG" ] && command -v python3 >/dev/null 2>&1 && [ -f "$DEST/scripts/config-util.py" ]; then
  OUT="$(python3 "$DEST/scripts/config-util.py" v2-remove "$CFG" "$PLUGIN_DIR" 2>&1 || true)"
  case "$OUT" in changed*) echo "[ok] $(t un_plugin)" ;; esac
fi
rm -rf "$PLUGIN_DIR"

for prof in "$HOME/.bashrc" "$HOME/.profile"; do
  [ -f "$prof" ] || continue
  awk '
    /# OpenTermuxCode PATH/ { skip = 1; next }
    skip == 1 && /export PATH="\$HOME\/\.local\/bin:\$PATH"/ { skip = 0; next }
    { skip = 0; print }
  ' "$prof" > "$prof.otc.$$" 2>/dev/null && mv "$prof.otc.$$" "$prof"
done
rm -f "$HOME/.config/fish/conf.d/opentermuxcode.fish"

AG="$HOME/.config/opencode/AGENTS.md"
if [ -f "$AG" ] && grep -qs '<!-- opentermuxcode -->' "$AG"; then
  awk '
    /^<!-- opentermuxcode -->$/ { skip = 1; next }
    /^<!-- \/opentermuxcode -->$/ { skip = 0; next }
    skip == 0 { print }
  ' "$AG" > "$AG.otc.$$" 2>/dev/null && mv "$AG.otc.$$" "$AG"
fi

BOOT_SH="$HOME/.termux/boot/opentermuxcode.sh"
if [ -f "$BOOT_SH" ]; then
  rm -f "$BOOT_SH"
  echo "[ok] $(t boot_removed)"
fi

rm -rf "$DEST"
case "$SELF" in */otc-uninstall.*.sh) rm -f "$SELF" ;; esac
echo "[ok] $(t un_done)"
exit 0
