#!/usr/bin/env bash
# OpenTermuxCode: installs OpenCode natively on Termux.
#   aarch64 -> Hope2333/opencode-termux .deb (native bionic OpenCode v2)
#   arm     -> nawa316/opencode-armv7-termux .deb (Node + OpenTUI, 32-bit ARM)
# Falls back to `pkg install opencode` / `npm install -g opencode-ai`.
set -u

SELF="$(readlink -f "$0" 2>/dev/null || printf '%s' "$0")"
HERE="$(cd "$(dirname "$SELF")" && pwd)"
# shellcheck source=/dev/null
. "$HERE/i18n.sh"
# shellcheck source=/dev/null
. "$HERE/platform.sh"

TERMUX_PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"

termux_yes() {
  [ "$OUC_OS" = android ] && [ -d "$TERMUX_PREFIX" ] && command -v dpkg >/dev/null 2>&1
}

api_release() {
  curl -fsSL --noproxy '*' -m 30 "https://api.github.com/repos/$1/releases/latest" 2>/dev/null
}

asset_urls() {
  grep -o '"browser_download_url"[[:space:]]*:[[:space:]]*"[^"]*"' | sed -E 's/.*"([^"]+)"$/\1/'
}

dl() { curl -fsSL --noproxy '*' -m 300 "$1" -o "$2" 2>/dev/null; }

install_deb() {
  local deb="$1"
  dpkg -i "$deb" >/dev/null 2>&1 && return 0
  apt-get install -f -y >/dev/null 2>&1 || true
  dpkg -i "$deb" >/dev/null 2>&1 && return 0
  apt-get install -y "$deb" >/dev/null 2>&1
}

finish_verify() {
  local real v
  hash -r 2>/dev/null || true
  real="$(otc_find_real_opencode 2>/dev/null || true)"
  v=""
  [ -n "$real" ] && v="$("$real" --version 2>/dev/null | head -n1)"
  if [ -n "$v" ]; then
    echo "[ok] $(t oc_installed "$v ($real)")"
  else
    echo "[warn] $(t oc_verify_fail)"
  fi
  if [ -x "$TERMUX_PREFIX/bin/node" ]; then
    if "$TERMUX_PREFIX/bin/node" --experimental-ffi -e "" >/dev/null 2>&1; then
      echo "[ok] $(t oc_tui_ready)"
    else
      echo "[warn] $(t oc_node_old)"
    fi
  fi
}

fallback_generic() {
  echo "[..] $(t oc_fallback_pkg)"
  if pkg install -y opencode >/dev/null 2>&1; then finish_verify; return 0; fi
  if command -v npm >/dev/null 2>&1; then
    echo "[..] $(t oc_fallback_npm)"
    if npm install -g opencode-ai >/dev/null 2>&1; then finish_verify; return 0; fi
  fi
  echo "[err] $(t oc_dl_fail)"
  return 1
}

install_arm64() {
  local tmp api tag asset base want got ok=0
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/otc-oc.XXXXXX" 2>/dev/null || echo "/tmp/otc-oc.$$")"
  mkdir -p "$tmp" || return 1
  api="$(api_release Hope2333/opencode-termux || true)"
  tag="$(printf '%s' "$api" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  asset=""
  if [ -n "$tag" ]; then
    asset="$(printf '%s' "$api" | asset_urls | grep -E '/opencode_[0-9][^/]*_aarch64\.deb$' | sort -V | tail -n1)"
  fi
  if [ -n "$asset" ]; then
    base="$(basename "$asset")"
    echo "[..] $(t oc_arm64 "$base")"
    if dl "$asset" "$tmp/oc.deb" \
       && dl "https://github.com/Hope2333/opencode-termux/releases/download/$tag/SHA256SUMS.txt" "$tmp/SHA256SUMS.txt"; then
      want="$(awk -v b="$base" '{n=$2; sub(/^\*/,"",n); if (n==b) {print $1; exit}}' "$tmp/SHA256SUMS.txt")"
      got="$(ouc_sha256 "$tmp/oc.deb" 2>/dev/null || true)"
      if [ -n "$want" ] && [ "$want" = "$got" ]; then
        ok=1
      else
        echo "[err] $(t oc_sha_fail "$base")"
      fi
    else
      echo "[warn] $(t oc_dl_fail)"
    fi
  else
    echo "[warn] $(t oc_dl_fail)"
  fi
  if [ "$ok" = 1 ] && install_deb "$tmp/oc.deb"; then
    rm -rf "$tmp"
    finish_verify
    return 0
  fi
  rm -rf "$tmp"
  fallback_generic
}

install_arm32() {
  local tmp api tag asset base want got
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/otc-oc.XXXXXX" 2>/dev/null || echo "/tmp/otc-oc.$$")"
  mkdir -p "$tmp" || return 1

  echo "[..] $(t oc_deps)"
  pkg install -y ca-certificates curl ripgrep >/dev/null 2>&1 || true
  if ! command -v node >/dev/null 2>&1; then
    pkg install -y nodejs >/dev/null 2>&1 || pkg install -y nodejs-lts >/dev/null 2>&1 || true
  fi

  api="$(api_release nawa316/opencode-armv7-termux || true)"
  tag="$(printf '%s' "$api" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n1)"
  asset=""
  if [ -n "$tag" ]; then
    asset="$(printf '%s' "$api" | asset_urls | grep -E '/opencode_[^/]*_arm\.deb$' | sort -V | tail -n1)"
  fi
  if [ -z "$asset" ]; then
    tag="v2.4.1-3"
    asset="https://github.com/nawa316/opencode-armv7-termux/releases/download/$tag/opencode_2.4.1-3_arm.deb"
  fi
  base="$(basename "$asset")"
  echo "[..] $(t oc_arm32 "$base")"
  if ! dl "$asset" "$tmp/oc.deb" || ! dl "$asset.sha256" "$tmp/oc.deb.sha256"; then
    echo "[warn] $(t oc_dl_fail)"
    rm -rf "$tmp"
    return 1
  fi
  want="$(awk '{print $1; exit}' "$tmp/oc.deb.sha256" | tr -d '\r')"
  got="$(ouc_sha256 "$tmp/oc.deb" 2>/dev/null || true)"
  if [ -z "$want" ] || [ "$want" != "$got" ]; then
    echo "[err] $(t oc_sha_fail "$base")"
    rm -rf "$tmp"
    return 1
  fi
  if ! install_deb "$tmp/oc.deb"; then
    echo "[err] $(t oc_inst_fail "$base")"
    rm -rf "$tmp"
    return 1
  fi
  rm -rf "$tmp"
  finish_verify
}

main() {
  local real v
  real="$(otc_find_real_opencode 2>/dev/null || true)"
  if [ "${OTC_FORCE_OPENCODE:-0}" != 1 ] && [ -n "$real" ]; then
    v="$("$real" --version 2>/dev/null | head -n1)"
    if [ -n "$v" ]; then
      echo "[ok] $(t oc_already "$v" "$real")"
      return 0
    fi
  fi
  if ! termux_yes; then
    echo "[i] $(t oc_not_termux)"
    return 0
  fi
  local arch
  arch="$(dpkg --print-architecture 2>/dev/null || true)"
  case "$arch" in
    aarch64|arm64) install_arm64 ;;
    arm|armhf|armel) install_arm32 ;;
    *) echo "[err] $(t oc_arch "${arch:-?}")"; return 1 ;;
  esac
}

main "$@"
