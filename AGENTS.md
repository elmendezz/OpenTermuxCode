# AGENTS.md — OpenTermuxCode (Termux/Android only)

Scope guard: these rules apply only inside Termux on Android. Treat the host
as Termux when one of these is true:

```bash
[ -n "${TERMUX_VERSION:-}" ] || [ -d /data/data/com.termux/files/usr ]
```

Outside Termux (e.g. a checkout on Windows/Linux desktop) this file is
read-only reference: do not apply the Termux path or permission rules, and
only run `tests/smoke.sh` (on Windows use Git Bash) plus `bash -n` / syntax
checks.

## Environment (Termux)

- `$PREFIX` = `/data/data/com.termux/files/usr`, `$HOME` =
  `/data/data/com.termux/files/home`.
- No systemd, no glibc, no `/tmp` (use `$TMPDIR` or `$PREFIX/tmp`).
- `bash`, `fish`, `node`, `python3`, `curl`, `proot`, `tor`, `ssh` live in
  `$PREFIX/bin`. Packages come from `pkg install` (never the system `apt`).
- Boot hook is only `~/.termux/boot/*.sh` (Termux:Boot); wake-lock via
  `termux-wake-lock`.
- Runtime dir: `$DEST` = `${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}`.

## sudo (optional)

Detect privilege once; never prompt on stdout and never assume root:

```bash
if command -v sudo >/dev/null 2>&1 && sudo -n true 2>/dev/null; then SUDO=sudo; else SUDO=; fi
```

- With working `sudo`: use it only for operations that truly need it (reading
  protected system paths or system networking, and only when the user asks).
- Without `sudo` (normal Termux): do not try `su`/`tsu`, do not run `sudo`
  blindly; continue with user paths under `$HOME`/`$PREFIX`.
- Never use `sudo`/root for `pkg`, `node`, `python3`, `opencode` or files under
  `$HOME` / `$PREFIX` (it breaks ownership and Termux packages).
- Do not change privileges or install privileged helpers without explicit
  user permission.

## Project map

- `install.sh` / `uninstall.sh` — installer/uninstaller; copies `scripts/*.sh`
  and `scripts/pool-router.mjs` to `$DEST/scripts/`, plugin to
  `~/.config/opencode/plugins/opencode-warp-retry`, writes the boot script and
  a managed `AGENTS.md` block in `~/.config/opencode/AGENTS.md`.
- `scripts/lane.sh` — OpenCode launcher shim: always points OpenCode at the
  local proxy `127.0.0.1:8789` (never direct), sets the TLS cipher order fix.
- `scripts/platform.sh` — platform/backend detection and helpers
  (`ouc_proxy_ready`, `ouc_daemon_argv`, `ouc_serialize`, ...).
- `scripts/pool.sh` — WARP/Tor pool manager: slots `w1..w3` (usque on
  `127.0.0.1:8790-8792`, configs `etc/usque-1..3.json`) and `tor`
  (dedicated HTTPTunnelPort `127.0.0.1:19050`, config `etc/torrc`, data in
  `$DEST/var/tor`). Subcommands: `start|stop|status|next|tick|refill-one`.
- `scripts/pool-router.mjs` — Node stdlib fail-closed router on
  `127.0.0.1:8789`; forwards to the active slot from `run/pool/active`,
  drops open sockets on switch, answers 502 without an active slot.
- `scripts/warp-start.sh`, `warp-stop.sh`, `warp-guard.sh`, `recycle.sh`,
  `warp-hop.sh` — usque pool dispatchers (`recycle.sh` = switch to next warm
  exit, Tor backup, wait/refill if all are spent); `*-legacy.sh` keep the old
  single-tunnel behavior for other backends. `warp-guard.sh` also restarts the
  OpenCode service through the shim if its process lost the proxy/TLS env.
- `plugin/opencode-warp-retry/index.ts` — OpenCode v2 retry plugin: on a
  free-limit/429 error runs `recycle.sh` and retries once a new egress IP is
  visible through `127.0.0.1:8789`; if the session still fails on the free
  limit, rotates to a different IP and injects a synthetic auto-continue
  (bounded, cancelled by user input/interrupt).
- `tests/smoke.sh` — offline smoke suite; must stay green.

## Work rules

- Shell scripts must pass `bash -n`; Node files must pass `node --check`.
- Keep it dependency-free beyond Termux packages already used; do not add
  npm/pip packages.
- Every user-visible string goes through `i18n.sh`; keep English and Spanish
  keys in parity (`tests/smoke.sh` checks this).
- New scripts in `scripts/` are installed verbatim by `install.sh`.
- Run `bash tests/smoke.sh` before any commit/push. On non-Termux Windows use:
  `& 'C:\Program Files\Git\bin\bash.exe' tests/smoke.sh`.
- Commit or push only when the user asks, and only after tests pass.

## Network policy (fail-closed)

- All OpenCode traffic must leave through the local router `127.0.0.1:8789`
  (WARP pool, Tor fallback). There is no direct connection and no bypass.
- `NO_PROXY` only includes loopback (`localhost,127.0.0.1,::1,0.0.0.0`).
- Do not change `OUC_WARP_PROXY`, the router, `usque` slots, the dedicated Tor
  (`127.0.0.1:19050`) or the running OpenCode server without telling the user.
- `~/.local/share/opentermuxcode/.no-warp` disables tunnels; OpenCode then
  fails closed. Never add a direct fallback.
- The OpenCode server listens on `0.0.0.0:4096` for the phone's LAN/app only.
  Never expose it to the internet (`opencode pair --remote`) without explicit
  permission.

## Do not touch

- The user's own Tor on `0.0.0.0:9050` and any other process not started by
  this project.
- Other scripts in `~/.termux/boot/` not named `opentermuxcode.sh`.
- Unrelated user processes/sessions (e.g. `node server.js`, interactive
  `opencode` sessions).
- Never use broad `pkill -f usque` / `pkill -f tor`; stop slots by their
  `run/pool/<slot>.pid` or their specific config path.

## Logs & diagnostics

- `$DEST/logs/boot.log` — boot sequence; `$DEST/guard/guard.log` — guard;
  `$DEST/logs/pool.log` — pool switches/refills; `$DEST/logs/router.log`,
  `$DEST/logs/router-err.log`; `$DEST/logs/w1..w3.log`, `tor.log`;
  `$DEST/logs/retry-plugin.log`; OpenCode: `~/.local/share/opencode/log/opencode.log`.
- State: `$DEST/run/pool/{active,state.*,ip.*,*.pid}`, OpenCode service:
  `~/.local/state/opencode/service.json`, `~/.config/opencode/service.json`.
- Checks: `bash $DEST/scripts/pool.sh status`,
  `ss -ltnp | grep -E ':(8789|8790|8791|8792|19050|4096)'`,
  `curl --noproxy '' -x http://127.0.0.1:8789 https://www.cloudflare.com/cdn-cgi/trace`,
  `opencode service status`.

## Security

- Never write the OpenCode service password, `usque*.json`, Tor keys or any
  token into the repo, docs, logs or chat messages.
- Never commit `etc/`, `run/`, `logs/`, `var/` runtime data.
