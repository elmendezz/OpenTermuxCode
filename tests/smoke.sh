#!/usr/bin/env bash
# Smoke tests for OpenTermuxCode (run with bash from the repo root).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
FAIL=0
pass() { printf 'ok   %s\n' "$*"; }
fail() { printf 'FAIL %s\n' "$*"; FAIL=$((FAIL + 1)); }
assert_eq() { if [ "$1" = "$2" ]; then pass "$3"; else fail "$3 (got '$1', want '$2')"; fi; }

PY="${PYTHON:-python3}"
command -v "$PY" >/dev/null 2>&1 || PY=python

# 1) syntax check
for f in "$ROOT"/install.sh "$ROOT"/uninstall.sh "$ROOT"/get.sh "$ROOT"/bin/opencode-shim "$ROOT"/scripts/*.sh; do
  if bash -n "$f" 2>/dev/null; then pass "bash -n $(basename "$f")"; else fail "bash -n $(basename "$f")"; fi
done

# 2) i18n key parity + every statically used key exists
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/home" "$TMP/bin"
HOME="$TMP/home" bash -c '
  . "$1/scripts/i18n.sh"
  printf "%s\n" "${!OTC_EN[@]}" | sort > "$2/en.txt"
  printf "%s\n" "${!OTC_ES[@]}" | sort > "$2/es.txt"
' _ "$ROOT" "$TMP"
if diff -u "$TMP/en.txt" "$TMP/es.txt" > "$TMP/i18n.diff"; then
  pass "i18n key parity"
else
  fail "i18n key parity"; cat "$TMP/i18n.diff"
fi
used="$(grep -rhoE '\bt [a-z][a-z0-9_]*' "$ROOT/scripts" "$ROOT/install.sh" "$ROOT/uninstall.sh" \
  | sed 's/^t //' | sort -u)"
missing=""
for k in $used; do
  grep -q "\[$k\]=" "$ROOT/scripts/i18n.sh" || missing="$missing $k"
done
if [ -z "$missing" ]; then pass "i18n keys used exist ($(printf '%s\n' $used | wc -l | tr -d ' ') keys)"; else fail "missing i18n keys:$missing"; fi

# 3) no visible credits in UI/READMEs
if grep -qE 'ItzSagarOp|sagarxmodder|Hope2333|nawa316|Deury08|Diniboy1123|lipey1' \
   "$ROOT/scripts/i18n.sh" "$ROOT/scripts/menu.sh" "$ROOT/install.sh" "$ROOT/README.md" "$ROOT/README.es.md" 2>/dev/null; then
  fail "credits should not show in UI/READMEs"
else
  pass "no credits in UI/READMEs"
fi

# 4) boot auto-start wiring
grep -q 'BOOT_DIR="$HOME/.termux/boot"' "$ROOT/install.sh" && grep -q 'opentermuxcode.sh' "$ROOT/install.sh" && pass "install writes boot script path" || fail "install boot script path"
grep -q 'Termux:Boot' "$ROOT/install.sh" && pass "install mentions Termux:Boot" || fail "install Termux:Boot guide"
grep -q 'service start' "$ROOT/install.sh" && pass "boot script starts OpenCode server" || fail "boot script starts OpenCode server"
grep -q 'termux/boot/opentermuxcode.sh' "$ROOT/uninstall.sh" && pass "uninstall removes boot script" || fail "uninstall boot script removal"

# 5) platform matrix
cat > "$TMP/bin/uname" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -s) printf '%s\n' "${FAKE_S:-Linux}" ;;
  -m) printf '%s\n' "${FAKE_M:-x86_64}" ;;
  *) printf '%s\n' "${FAKE_S:-Linux}" ;;
esac
EOF
cat > "$TMP/bin/dpkg" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = "--print-architecture" ] && printf '%s\n' "${FAKE_DPKG:-armhf}"
EOF
cat > "$TMP/bin/getprop" <<'EOF'
#!/usr/bin/env bash
echo ""
EOF
chmod +x "$TMP/bin/"*

platform_case() {
  local label="$1" want="$2"; shift 2
  local got
  got="$(env -i HOME="$TMP/home" PATH="$TMP/bin:/usr/bin:/bin" "$@" bash -c '
    . "$1/scripts/platform.sh"
    ouc_daemon_argv /tmp/conf 8789
    printf "%s|%s|%s|%s|%s|%s|%s|%s|%s\n" "$OUC_OS" "$OUC_ARCH" "$OUC_WARP_BACKEND" "$OUC_BIN_NAME" \
      "$OUC_USE_PROOT" "$(ouc_asset_name).$(ouc_archive_ext)" \
      "$(ouc_asset_supported && echo yes || echo no)" "$(basename "$(ouc_config_path "$PWD")")" "${OUC_ARGV[*]}"
  ' _ "$ROOT")"
  assert_eq "$got" "$want" "platform $label"
}
TP="PREFIX=/data/data/com.termux/files/usr"
platform_case "armv7l termux" \
  "android|armv7|usque|usque|1|usque_5.0.0_linux_armv7.zip|yes|usque.json|-c /tmp/conf l4-http-proxy -b 127.0.0.1 -p 8789" \
  FAKE_S=Linux FAKE_M=armv7l "$TP"
platform_case "armv8l termux" \
  "android|armv7|usque|usque|1|usque_5.0.0_linux_armv7.zip|yes|usque.json|-c /tmp/conf l4-http-proxy -b 127.0.0.1 -p 8789" \
  FAKE_S=Linux FAKE_M=armv8l "$TP"
platform_case "unknown+dpkg armhf termux" \
  "android|armv7|usque|usque|1|usque_5.0.0_linux_armv7.zip|yes|usque.json|-c /tmp/conf l4-http-proxy -b 127.0.0.1 -p 8789" \
  FAKE_S=Linux FAKE_M=unknown FAKE_DPKG=armhf "$TP"
platform_case "aarch64 termux" \
  "android|arm64|minimal|warp-minimal|1|warp-minimal_v0.4.0_android_arm64.tar.gz|yes|config.json|-config /tmp/conf" \
  FAKE_S=Linux FAKE_M=aarch64 "$TP"
platform_case "armv7 termux minimal forced" \
  "android|armv7|minimal|warp-minimal|1|warp-minimal_v0.4.0_android_armv7.tar.gz|no|config.json|-config /tmp/conf" \
  FAKE_S=Linux FAKE_M=armv7l "$TP" OUC_WARP_BACKEND=minimal
platform_case "usque android arm64" \
  "android|arm64|usque|usque|1|usque_5.0.0_android_arm64.zip|yes|usque.json|-c /tmp/conf l4-http-proxy -b 127.0.0.1 -p 8789" \
  FAKE_S=Linux FAKE_M=aarch64 "$TP" OUC_WARP_BACKEND=usque
platform_case "linux aarch64" \
  "linux|arm64|minimal|warp-minimal|0|warp-minimal_v0.4.0_linux_arm64.tar.gz|yes|config.json|-config /tmp/conf" \
  FAKE_S=Linux FAKE_M=aarch64
platform_case "linux x86_64" \
  "linux|amd64|minimal|warp-minimal|0|warp-minimal_v0.4.0_linux_amd64.tar.gz|yes|config.json|-config /tmp/conf" \
  FAKE_S=Linux FAKE_M=x86_64
platform_case "usque linux amd64" \
  "linux|amd64|usque|usque|0|usque_5.0.0_linux_amd64.zip|yes|usque.json|-c /tmp/conf l4-http-proxy -b 127.0.0.1 -p 8789" \
  FAKE_S=Linux FAKE_M=x86_64 OUC_WARP_BACKEND=usque

# 6) config-util.py
CFG="$TMP/cfg/opencode.jsonc"
mkdir -p "$TMP/cfg"
cat > "$CFG" <<'EOF'
{
  // user comment
  "theme": "dark",
  "plugins": [
    "some-other-plugin",
  ],
}
EOF
out="$("$PY" "$ROOT/scripts/config-util.py" v2-add "$CFG" "plugin-dir" "http://127.0.0.1:8789" "bash recycle.sh")"
case "$out" in changed*) pass "config v2-add jsonc" ;; *) fail "config v2-add jsonc ($out)" ;; esac
out2="$("$PY" "$ROOT/scripts/config-util.py" v2-add "$CFG" "plugin-dir" "http://127.0.0.1:8789" "bash recycle.sh")"
assert_eq "$out2" "unchanged" "config v2-add idempotent"
chk="$("$PY" -c 'import json,sys; d=json.load(open(sys.argv[1])); p=[x for x in d["plugins"] if isinstance(x,dict) and x.get("package")=="plugin-dir"][0]; print(p["options"]["proxyUrl"], "|", p["options"]["recycleCmd"], "|", d["theme"])' "$CFG" 2>&1)"
assert_eq "$chk" "http://127.0.0.1:8789 | bash recycle.sh | dark" "config fields written"
out3="$("$PY" "$ROOT/scripts/config-util.py" v2-remove "$CFG" "plugin-dir")"
case "$out3" in changed*) pass "config v2-remove" ;; *) fail "config v2-remove ($out3)" ;; esac
chk2="$("$PY" -c 'import json,sys; d=json.load(open(sys.argv[1])); print(len(d["plugins"]), d["plugins"][0])' "$CFG" 2>&1)"
assert_eq "$chk2" "1 some-other-plugin" "config keeps other plugins"

# 7) plugin patched
grep -q 'recycleCmd' "$ROOT/plugin/opencode-warp-retry/index.ts" && pass "plugin has recycleCmd" || fail "plugin recycleCmd"
grep -q 'opentermuxcode/logs/retry-plugin.log' "$ROOT/plugin/opencode-warp-retry/index.ts" && pass "plugin log path" || fail "plugin log path"

# 8) armv7 install: refresh pkg lists, repair broken apt, ensure Node FFI, show dpkg errors
grep -q 'pkg update -y' "$ROOT/install.sh" && pass "install refreshes pkg lists" || fail "install refreshes pkg lists"
grep -q 'oc_node_upgrade' "$ROOT/install.sh" && pass "install checks Node FFI on armv7" || fail "install checks Node FFI"
if grep -q 'pkg update -y' "$ROOT/scripts/install-opencode.sh" \
   && grep -q 'ensure_node_ffi' "$ROOT/scripts/install-opencode.sh" \
   && grep -q -- '--experimental-ffi' "$ROOT/scripts/install-opencode.sh" \
   && grep -q 'otc_apt_repair' "$ROOT/scripts/install-opencode.sh" \
   && grep -q 'if dpkg -i "$deb"; then return 0; fi' "$ROOT/scripts/install-opencode.sh"; then
  pass "arm32 installer upgrades Node and shows dpkg errors"
else
  fail "arm32 node/dpkg handling"
fi
if grep -q 'otc_apt_healthy' "$ROOT/install.sh" && grep -q 'otc_apt_repair' "$ROOT/install.sh" \
   && grep -q 'nodejs-lts-' "$ROOT/install.sh" && grep -q 'nodejs-lts-' "$ROOT/scripts/install-opencode.sh"; then
  pass "installer repairs broken apt and replaces nodejs-lts"
else
  fail "apt repair wiring"
fi

# 8c) usque registration passes the CA bundle (Go on Android ignores Termux's store)
mkdir -p "$TMP/fakebin"
cat > "$TMP/fakebin/usque" <<'EOF'
#!/usr/bin/env bash
printf 'cert=%s\n' "${SSL_CERT_FILE:-}" > "$FAKE_OUT"
EOF
chmod +x "$TMP/fakebin/usque"
printf 'dummy\n' > "$TMP/dummy-ca"
got_reg="$(env -i HOME="$TMP/home" PATH="$TMP/fakebin:/usr/bin:/bin" FAKE_OUT="$TMP/usque.out" http_proxy=http://bad \
  bash -c '. "$1/scripts/platform.sh"; OUC_USE_PROOT=0; OUC_CA="$2"; ouc_register_usque "$3" "$4"; echo rc=$?' \
  _ "$ROOT" "$TMP/dummy-ca" "$TMP/fakebin/usque" "$TMP/conf/usque.json" 2>&1)"
assert_eq "$(printf '%s\n' "$got_reg" | tail -n1)" "rc=0" "usque register runs with proxy unset"
assert_eq "$(cat "$TMP/usque.out" 2>/dev/null)" "cert=$TMP/dummy-ca" "usque register passes SSL_CERT_FILE"

# 8b) otc_termux_pkgs repairs a broken apt state and retries
FAKEBIN="$TMP/fakebin"
mkdir -p "$FAKEBIN"
cat > "$FAKEBIN/apt-get" <<'EOF'
#!/usr/bin/env bash
printf 'apt-get %s\n' "$*" >> "$FAKE_LOG"
case "${1:-}" in check) [ -e "$FAKE_STATE" ] && exit 100 || exit 0 ;; esac
exit 0
EOF
cat > "$FAKEBIN/pkg" <<'EOF'
#!/usr/bin/env bash
printf 'pkg %s\n' "$*" >> "$FAKE_LOG"
case "${1:-}" in
  upgrade) rm -f "$FAKE_STATE" "$FAKE_INSTALL_BROKEN"; exit 0 ;;
  install)
    if [ -e "$FAKE_STATE" ] || [ -e "$FAKE_INSTALL_BROKEN" ]; then
      echo "E: Unmet dependencies." >&2; exit 100
    fi
    exit 0 ;;
esac
exit 0
EOF
cat > "$FAKEBIN/dpkg" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
chmod +x "$FAKEBIN/"*
# (a) apt check reports broken state: repair first, then install succeeds
touch "$TMP/broken"
: > "$TMP/apt.log"
out="$(env -i HOME="$TMP/home" PATH="$FAKEBIN:/usr/bin:/bin" FAKE_STATE="$TMP/broken" FAKE_LOG="$TMP/apt.log" \
  bash -c '. "$1/scripts/platform.sh"; otc_termux_pkgs demo-pkg; echo rc=$?' _ "$ROOT" 2>&1)"
assert_eq "$(printf '%s\n' "$out" | tail -n1)" "rc=0" "termux_pkgs repairs broken apt and succeeds"
if grep -q 'pkg upgrade' "$TMP/apt.log" && [ "$(grep -c 'pkg install' "$TMP/apt.log")" -ge 1 ]; then
  pass "termux_pkgs repairs before install"
else
  fail "termux_pkgs repair order"
fi
# (b) apt check passes but install fails: repair and retry once
touch "$TMP/install-broken"
: > "$TMP/apt2.log"
out2="$(env -i HOME="$TMP/home" PATH="$FAKEBIN:/usr/bin:/bin" FAKE_INSTALL_BROKEN="$TMP/install-broken" FAKE_LOG="$TMP/apt2.log" \
  bash -c '. "$1/scripts/platform.sh"; otc_termux_pkgs demo-pkg; echo rc=$?' _ "$ROOT" 2>&1)"
assert_eq "$(printf '%s\n' "$out2" | tail -n1)" "rc=0" "termux_pkgs retries failed install after repair"
if grep -q 'pkg upgrade' "$TMP/apt2.log" && [ "$(grep -c 'pkg install' "$TMP/apt2.log")" = 2 ]; then
  pass "termux_pkgs install retry count"
else
  fail "termux_pkgs install retry count ($(grep -c 'pkg install' "$TMP/apt2.log"))"
fi

# 9) lane: fail-closed WARP lane. Node apps always get the proxy + NODE_USE_ENV_PROXY;
# tunnel down or .no-warp never falls back to direct; NO_PROXY is loopback only.
LANE="$TMP/lanebin"
LANE2="$TMP/lanebin2"
mkdir -p "$LANE" "$LANE2"
cat > "$LANE/curl" <<'EOF'
#!/usr/bin/env bash
printf 'ip=203.0.113.7\nwarp=on\n{"healthy":2}\n'
EOF
cat > "$LANE2/curl" <<'EOF'
#!/usr/bin/env bash
exit 7
EOF
cat > "$TMP/real-opencode" <<'EOF'
#!/usr/bin/env bash
printf '%s|%s|%s|%s\n' "${NODE_USE_ENV_PROXY:-}" "${HTTPS_PROXY:-}" "${NO_PROXY:-}" "${NODE_OPTIONS:-}"
EOF
chmod +x "$LANE/curl" "$LANE2/curl" "$TMP/real-opencode"
LD="$TMP/lanedest"
mkdir -p "$LD/scripts" "$LD/run" "$LD/logs"
cp "$ROOT/scripts/i18n.sh" "$ROOT/scripts/platform.sh" "$ROOT/scripts/lane.sh" "$LD/scripts/"
printf '#!/usr/bin/env bash\nexit 0\n' > "$LD/scripts/warp-start.sh"
lane_run() { # $1=curl bin dir, extra env via remaining args
  local bin="$1"; shift
  env -i PATH="$bin:/usr/bin:/bin" HOME="$TMP/home" OUC_WARP_DEST="$LD" OTC_REAL_BIN="$TMP/real-opencode" "$@" \
    bash "$LD/scripts/lane.sh" 2>/dev/null
}
lane_out="$(lane_run "$LANE")"
assert_eq "$(printf '%s\n' "$lane_out" | cut -d'|' -f1-3)" "1|http://127.0.0.1:8789|localhost,127.0.0.1,::1,0.0.0.0" \
  "lane sets proxy + NODE_USE_ENV_PROXY (loopback NO_PROXY) when tunnel healthy"
assert_eq "$(printf '%s' "${lane_out#*|*|*|}" | grep -o -- '--tls-cipher-list=' | wc -l | tr -d ' ')" "1" \
  "lane sets TLS cipher list once"
lane_down="$(lane_run "$LANE2")"
assert_eq "$(printf '%s\n' "$lane_down" | cut -d'|' -f1-3)" "1|http://127.0.0.1:8789|localhost,127.0.0.1,::1,0.0.0.0" \
  "lane fails closed (keeps proxy env) when tunnel is down"
touch "$LD/.no-warp"
lane_nw="$(lane_run "$LANE")"
assert_eq "$(printf '%s\n' "$lane_nw" | cut -d'|' -f1-3)" "1|http://127.0.0.1:8789|localhost,127.0.0.1,::1,0.0.0.0" \
  "lane ignores .no-warp (no direct fallback)"
lane_pre="$(lane_run "$LANE" NODE_OPTIONS="--tls-cipher-list=preset")"
assert_eq "$(printf '%s\n' "$lane_pre" | cut -d'|' -f4)" "--tls-cipher-list=preset" \
  "lane does not duplicate an existing TLS cipher list"

# 9b) armv7 web UI archive self-heal (empty app-archive.bin -> verified download)
ARCHBIN="$TMP/archbin"
mkdir -p "$ARCHBIN"
cat > "$ARCHBIN/curl" <<'EOF'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift 2 ;; *) shift ;; esac
done
[ -n "$out" ] && printf 'fresh-archive' > "$out"
EOF
chmod +x "$ARCHBIN/curl"
AR="$TMP/archive/usr/lib/opencode"
mkdir -p "$AR/assets"
: > "$AR/opencode.mjs"
: > "$AR/assets/app-archive.bin"
arch_run_ok() {
  env -i PATH="$ARCHBIN:/usr/bin:/bin" HOME="$TMP/home" OPENCODE_NODE_ASSETS_DIR="$AR/assets" \
    bash -c '. "$1/scripts/i18n.sh"; . "$1/scripts/platform.sh"; ouc_sha256() { printf "%s\n" "$OTC_APP_ARCHIVE_SHA256"; }; otc_ensure_app_archive; echo rc=$?' _ "$ROOT" 2>&1
}
arch_run_bad() {
  env -i PATH="$ARCHBIN:/usr/bin:/bin" HOME="$TMP/home" OPENCODE_NODE_ASSETS_DIR="$AR/assets" \
    bash -c '. "$1/scripts/i18n.sh"; . "$1/scripts/platform.sh"; ouc_sha256() { echo deadbeef; }; otc_ensure_app_archive; echo rc=$?' _ "$ROOT" 2>&1
}
arch_out="$(arch_run_ok)"
assert_eq "$(printf '%s\n' "$arch_out" | tail -n1)" "rc=0" "app archive self-heal succeeds"
assert_eq "$(cat "$AR/assets/app-archive.bin")" "fresh-archive" "app archive self-heal replaces empty file"
printf 'keep-me' > "$AR/assets/app-archive.bin"
arch_out="$(arch_run_ok)"
assert_eq "$(cat "$AR/assets/app-archive.bin")" "keep-me" "app archive self-heal keeps valid file"
: > "$AR/assets/app-archive.bin"
arch_out="$(arch_run_bad)"
assert_eq "$(printf '%s\n' "$arch_out" | tail -n1)" "rc=1" "app archive self-heal rejects bad checksum"
assert_eq "$(wc -c < "$AR/assets/app-archive.bin" | tr -d ' ')" "0" "app archive self-heal leaves empty file on mismatch"
grep -q 'otc_ensure_app_archive' "$ROOT/scripts/install-opencode.sh" && grep -q 'otc_ensure_app_archive' "$ROOT/scripts/lane.sh" \
  && grep -q 'otc_ensure_app_archive' "$ROOT/scripts/warp-start.sh" && pass "app archive self-heal wired into install, lane and boot" \
  || fail "app archive self-heal wiring"

# 10) fish shell PATH integration
grep -q 'conf.d/opentermuxcode.fish' "$ROOT/install.sh" && pass "install writes fish conf" || fail "install fish conf"
grep -q 'conf.d/opentermuxcode.fish' "$ROOT/uninstall.sh" && pass "uninstall removes fish conf" || fail "uninstall fish conf"

# 11) WARP/Tor pool + AGENTS.md
[ -f "$ROOT/scripts/pool-router.mjs" ] && pass "pool-router.mjs present" || fail "pool-router.mjs missing"
[ -f "$ROOT/scripts/pool.sh" ] && pass "pool.sh present" || fail "pool.sh missing"
grep -q 'HTTPTunnelPort' "$ROOT/scripts/pool.sh" && grep -q '19050' "$ROOT/scripts/pool.sh" \
  && pass "pool has dedicated Tor (HTTPTunnelPort 19050)" || fail "pool lacks dedicated Tor"
grep -q 'usque-.*json\|slot_conf' "$ROOT/scripts/pool.sh" && pass "pool uses separate usque configs per slot" || fail "pool missing usque slots"
grep -q '"--state"' "$ROOT/scripts/pool-router.mjs" && grep -q '502' "$ROOT/scripts/pool-router.mjs" \
  && pass "router is fail-closed (502 without active slot)" || fail "router fail-closed check"
grep -q 'pool-router.mjs' "$ROOT/install.sh" && pass "install copies pool-router.mjs" || fail "install missing pool-router.mjs"
grep -q 'PKGS=.*procps tor' "$ROOT/install.sh" && pass "install includes tor package" || fail "install missing tor package"
grep -q 'ouc_proxy_ready' "$ROOT/scripts/lane.sh" && pass "lane accepts ip= (WARP or Tor)" || fail "lane uses non-pool health check"
grep -q 'pool.sh' "$ROOT/scripts/warp-start.sh" && grep -q 'pool.sh' "$ROOT/scripts/warp-stop.sh" \
  && pass "warp-start/stop dispatch to pool on usque" || fail "warp dispatchers"
grep -q 'pool.sh' "$ROOT/scripts/recycle.sh" && pass "recycle switches pool exits" || fail "recycle dispatcher"
grep -q 'recycleCmd' "$ROOT/plugin/opencode-warp-retry/index.ts" && grep -q '245_000\|240_000' "$ROOT/plugin/opencode-warp-retry/index.ts" \
  && pass "plugin recycle timeout covers waiting for a tunnel" || fail "plugin recycle timeout"
[ -f "$ROOT/AGENTS.md" ] && pass "AGENTS.md present" || fail "AGENTS.md missing"
grep -q 'TERMUX_VERSION' "$ROOT/AGENTS.md" && grep -q 'com.termux/files/usr' "$ROOT/AGENTS.md" \
  && pass "AGENTS.md scoped to Termux" || fail "AGENTS.md Termux guard"
grep -q 'sudo -n true' "$ROOT/AGENTS.md" && pass "AGENTS.md documents optional sudo" || fail "AGENTS.md sudo detection"
grep -qi 'fail-closed' "$ROOT/AGENTS.md" && grep -q '127.0.0.1:8789' "$ROOT/AGENTS.md" \
  && pass "AGENTS.md network policy" || fail "AGENTS.md network policy"
grep -q 'tsMSfPmKilBX7VItAeB03e6QHrpQ28cyrj8w_RFeeTE' "$ROOT/AGENTS.md" && fail "AGENTS.md leaks service password" || pass "AGENTS.md has no service password"
grep -q 'opentermuxcode -->' "$ROOT/install.sh" && grep -q 'opentermuxcode -->' "$ROOT/uninstall.sh" \
  && pass "managed AGENTS.md block installed/removed" || fail "managed AGENTS.md block"
if command -v node >/dev/null 2>&1; then
  node --check "$ROOT/scripts/pool-router.mjs" >/dev/null 2>&1 && pass "node --check pool-router.mjs" || fail "node --check pool-router.mjs"
fi

# 12) auto-continue after IP change + server proxy-env watchdog
grep -q 'session.execution.failed' "$ROOT/plugin/opencode-warp-retry/index.ts" \
  && grep -q 'session.synthetic\|ctx.session.synthetic' "$ROOT/plugin/opencode-warp-retry/index.ts" \
  && grep -q 'auto-continue' "$ROOT/plugin/opencode-warp-retry/index.ts" \
  && pass "plugin auto-continues failed sessions after IP rotation" || fail "plugin auto-continue wiring"
grep -q 'maxAutoContinues' "$ROOT/plugin/opencode-warp-retry/index.ts" \
  && grep -q 'session.inbox.enqueued' "$ROOT/plugin/opencode-warp-retry/index.ts" \
  && pass "plugin auto-continue is bounded and cancels on user input" || fail "plugin auto-continue bounds"
grep -q 'opencode_service_env_ok' "$ROOT/scripts/warp-guard.sh" \
  && grep -q 'NODE_USE_ENV_PROXY' "$ROOT/scripts/warp-guard.sh" \
  && grep -q 'service restart' "$ROOT/scripts/warp-guard.sh" \
  && pass "guard restarts OpenCode server without proxy env" || fail "guard proxy-env watchdog"

echo
if [ "$FAIL" -eq 0 ]; then echo "ALL PASS"; else echo "$FAIL FAILED"; exit 1; fi
