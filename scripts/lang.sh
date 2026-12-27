#!/usr/bin/env bash
# OpenTermuxCode: show or switch the language (otc-lang [es|en]).
set -u

SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
HERE="$(cd "$(dirname "$SELF")" && pwd)"
# shellcheck source=/dev/null
. "$HERE/i18n.sh"

if [ $# -eq 0 ]; then
  printf 'otc-lang: %s\n' "$OTC_LANG"
  exit 0
fi
otc_lang_switch "$1"
