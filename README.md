# OpenTermuxCode

**OpenCode + WARP tunnel for Termux — 32-bit and 64-bit ARM. No root.**

[English](README.md) | [Español](README.es.md)

OpenTermuxCode installs a ready-to-use OpenCode setup on Android/Termux: native
OpenCode for your CPU architecture, a local Cloudflare WARP proxy, automatic
exit rotation + retry when free-model limits hit, launchers, a bilingual menu,
and optional auto-start at boot.

## Features

- **32-bit and 64-bit ARM**: detects `aarch64`, `armv7l` and `armv8l` correctly
  and installs the matching native OpenCode build.
- **Rootless WARP tunnel**: local HTTP proxy on `127.0.0.1:8789` (`usque`
  static build on 32-bit ARM, `warp-minimal` on 64-bit).
- **Unlimited lane**: on a free-model quota / 429 / 5xx wall, rotates the WARP
  exit (/64) and retries automatically (retry plugin + background guard).
- **Bilingual**: English and español, switchable at any time.
- **Launchers + menu**: `opencode` (shim), `otc` / `oc` menu, `otc-doctor`,
  `otc-hop`, … added to PATH for bash and fish.
- **Boot auto-start**: installs a Termux:Boot script.

## Requirements

- Termux (install from F-Droid) on Android 7+ (API 24+) for 32-bit ARM,
  Android 9+ (API 28+) for 64-bit ARM.
- 64-bit ARM: native OpenCode v2 (installed automatically from the upstream
  release; no Node.js required).
- 32-bit ARM: Node.js >= 26.4 with `--experimental-ffi` (for the OpenCode TUI)
  and `ripgrep`; installed automatically with `pkg`.
- ~300 MB free storage, `curl`, outbound UDP 443 (Cloudflare WARP).
- Optional: [Termux:Boot](https://f-droid.org/packages/com.termux.boot/) for
  boot auto-start.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/elmendezz/OpenTermuxCode/main/get.sh | bash
```

With options:

```sh
curl -fsSL https://raw.githubusercontent.com/elmendezz/OpenTermuxCode/main/get.sh | bash -s -- --lang es
```

| Option | Meaning |
|---|---|
| `--lang es\|en` | UI language (also asked on first run / auto from `LANG`) |
| `--backend usque\|minimal` | Force WARP backend (default: `usque` on 32-bit ARM, `minimal` otherwise) |
| `--no-opencode` | Skip OpenCode installation |
| `--no-tunnel` | Install files without starting the tunnel |

Environment: `OUC_WARP_DEST` (runtime dir, default `~/.local/share/opentermuxcode`),
`OUC_WARP_PROXY`, `OUC_WARP_BACKEND`, `OTC_LANG`.

After install: `source ~/.bashrc`, then run `opencode` (or `otc` for the menu).

## Commands

| Command | Purpose |
|---|---|
| `opencode` | Launcher shim: opens the menu with no args in a TTY, otherwise runs OpenCode through the tunnel (`opencode run …`) |
| `otc` / `oc` | Interactive menu |
| `otc-hop` | Rotate WARP exit IP |
| `otc-start` / `otc-stop` | Start / stop tunnel + guard |
| `otc-doctor` | Full diagnostics |
| `otc-upgrade` | Update the WARP backend binary |
| `otc-lang es\|en` | Switch language |
| `otc-uninstall` | Remove OpenTermuxCode (OpenCode and config are kept) |

## Auto-start at boot (Termux:Boot)

When installed on Termux, the installer writes `~/.termux/boot/opentermuxcode.sh`
(takes a wake lock and starts the tunnel on boot). For it to run:

1. Install **Termux:Boot** from F-Droid.
2. Open it once after installing (and allow unrestricted battery for Termux if
   your ROM requires it).

Boot log: `~/.local/share/opentermuxcode/logs/boot.log`.

## How it works

```
opencode -> HTTPS_PROXY http://127.0.0.1:8789 -> usque / warp-minimal -> Cloudflare WARP
```

- The launcher shim always points OpenCode at the local proxy router
  (`127.0.0.1:8789`, fail-closed): if no tunnel is available, OpenCode fails
  and the tunnel self-heals in the background. It never falls back to the
  direct connection.
- On ARM/Termux (`usque`) the router sits in front of a pool: 3 warm WARP
  tunnels on internal ports 8790–8792 plus a dedicated Tor backup on 19050
  (your own Tor on 9050 is never touched). On a free-limit error the active
  exit is marked spent and the next warm one takes over (~1 s); the spent
  slot is restarted and refilled in the background with a fresh IP, forever.
  Tor is used only when every WARP exit is spent, and if nothing is usable the
  retry waits until some tunnel gets a working IP.
- On boot, the Termux:Boot script waits for the network, starts the pool and
  the OpenCode background server (`opencode service start`, port 4096).
  Connect from the app with `opencode pair` (one-time link, 5 min) or the
  server URL + password in `~/.config/opencode/service.json`.
- `AGENTS.md` documents Termux-only rules for coding agents (optional `sudo`
  handling, fail-closed network policy, do-not-touch list). On Termux the
  installer also keeps a managed copy inside `~/.config/opencode/AGENTS.md`.
- The retry plugin calls `scripts/recycle.sh` on free-limit errors, waits for
  `warp=on` with a new egress IP, and asks OpenCode to retry.
- A background guard watches OpenCode's log for free-limit errors and rotates
  the exit even without the plugin.
- Everything is local: the proxy binds `127.0.0.1`, no root, no TUN.

## 32-bit ARM notes

- `armv8l` (32-bit userland on a 64-bit kernel) is treated as armv7.
- The 32-bit WARP backend is the static `usque` linux_armv7 build (no dynamic
  loader needed).
- Android has no `/etc/resolv.conf`; both backends run under `proot` with
  `resolv.conf`/`hosts` bind mounts (`pkg install proot`).
- The OpenCode TUI needs Node.js >= 26.4 (`pkg install nodejs`). On armv7 the
  installer refreshes `pkg` and upgrades/replaces Node with the FFI-capable
  build; older Node still runs `opencode serve`.

## Troubleshooting

- `otc-doctor` shows platform, binary, daemon, tunnel health, egress IP, guard
  and plugin status.
- Tunnel down: `otc-start`; check `pkg install proot ca-certificates` and that
  outbound UDP 443 is allowed.
- Disable the tunnel: `touch ~/.local/share/opentermuxcode/.no-warp` (OpenCode
  then fails closed; there is no direct mode). Delete it and run `otc-start`.
- Logs: menu → Logs, `~/.local/share/opentermuxcode/logs/` and
  `~/.local/share/opencode/log/opencode.log`.

## License

MIT — see [LICENSE](LICENSE). Third-party notices are in [NOTICE.md](NOTICE.md).
