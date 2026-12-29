// opencode-warp-retry (OpenTermuxCode edition)
//
// Adapted from lipey1/opencode-warp-retry (MIT) via
// sagarxmodder/opencode-unlimited-termux (MIT). On a free-limit error it
// asks the tunnel pool to switch to the next warm exit (3 WARP tunnels, Tor
// as backup, waiting for a refill if all are spent), waits for a changed
// egress IP, then asks opencode to retry the request.
//
// Burnt-egress memory (openhop-style): quota counts per egress canon
// (IPv4 itself, IPv6 /64), so a free-limit marks the current canon burnt
// until the daily reset (~01:05 UTC) in run/pool/burnt (shared with
// pool.sh); rotations skip burnt canons and retry/auto-continue fire only
// on a clean (non-burnt, canon-changed) egress. A clean response un-burns
// the current egress. Like OpenHop it never gives up after N tries: it keeps
// hopping to fresh non-burnt egresses with pacing waits (1m/5m/15m) and
// continues only when a clean egress answers.
//
// IP-test-first (OpenHop ip_probe clone): after a hop, one tiny gateway
// request through the new egress decides before any chat is resumed --
// answers -> works (resume), free-limit 429 -> spent (burn the canon and
// hop again, chats untouched), anything else -> unknown (resume anyway,
// never worse than before). Working addresses are also paced OpenHop-style
// ((20,5m) (30,15m) (50,40m) since the daily reset) so the shared pool is
// spread over the day instead of hammered.
//
// Two recycle modes:
//   - recycleCmd: external command (bash -c), used by OpenTermuxCode for both
//     backends (usque stop+start / warp-minimal POST /recycle) via recycle.sh
//   - default: POST <proxyUrl>/recycle (warp-minimal HTTP admin endpoint)
//
// This plugin targets opencode v2 (session "retry" hook).

import { Plugin } from "@opencode/plugin"
import { execFile } from "node:child_process"
import { appendFileSync, existsSync, mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs"
import { connect as netConnect } from "node:net"
import { homedir } from "node:os"
import { dirname } from "node:path"

type Options = {
  proxyUrl?: string
  recycleCmd?: string | null
  recyclePath?: string
  curl?: string
  logFile?: string
  burntFile?: string
  retryDelayMs?: number
  maxRotations?: number
  maxAutoContinues?: number
  requireProxyEnv?: boolean
}

type RotationResult = {
  ok: boolean
  changed: boolean
  previousIp: string | null
  ip: string | null
}

type PendingAutoContinue = {
  stage: "rotating" | "continuing"
  attempts: number
  timer?: ReturnType<typeof setTimeout>
}

type PluginState = {
  inFlight: Promise<RotationResult> | null
  auto: Map<string, PendingAutoContinue>
  attempts: Map<string, { count: number; at: number }>
}

const DEFAULT_PROXY_URL = "http://127.0.0.1:8789"
const DEFAULT_RECYCLE_PATH = "/recycle"
const DEFAULT_RETRY_DELAY_MS = 1_200
const DEFAULT_MAX_ROTATIONS = 8
const DEFAULT_MAX_AUTO_CONTINUES = 5
// OpenHop-style pacing once the fast tries are spent: keep hopping to fresh
// non-burnt egresses with growing waits instead of giving up (OpenHop waits
// 5m/15m/40m again by addresses used per day).
// Capped at 300s so a fresh egress after the ~01:05 UTC reset is caught
// within minutes, never left waiting 15 min.
const PACE_LADDER_MS = [60_000, 180_000, 300_000]
const AUTO_CONTINUE_TEXT =
  "The free-model limit was hit, so the exit IP was rotated to a new one. Continue from where you left off without repeating completed work."
const TRACE_TIMEOUT_MS = 8_000
const TRACE_POLL_MS = 750
const TRACE_POLL_ATTEMPTS = 40
const SETTLE_MS = 800
const GATEWAY_URL = "https://opencode.ai/inference/openai/v1/chat/completions"
const PROBE_TIMEOUT_MS = 25_000
// OpenHop pacing steps: (working addresses since the ~01:05 UTC reset,
// seconds to leave after the last one). Shared WARP/Tor addresses are one
// pool for every user; a used-up address only returns at the daily reset.
const PACE_STEPS: ReadonlyArray<readonly [number, number]> = [
  [20, 300],
  [30, 900],
  [50, 2400],
]
// Extras hunted when the WARP pool is spent: fresh Tor circuits (NEWNYM) and
// free public HTTP proxies from no-login lists. Both give brand-new egress
// IPs for free, no account anywhere. HTTPS CONNECT stays end-to-end, so a
// free proxy sees destination metadata only, never plaintext.
const TOR_PROXY_URL = "http://127.0.0.1:19050"
const TOR_CONTROL_PORT = 19051
const TOR_HUNT_TRIES = 10
const FREEPROXY_LISTS: ReadonlyArray<readonly [string, string]> = [
  ["http", "https://raw.githubusercontent.com/monosans/proxy-list/main/proxies/http.txt"],
  ["http", "https://raw.githubusercontent.com/TheSpeedX/PROXY-List/master/http.txt"],
]
const FREEPROXY_MAX_CANDIDATES = 40
const FREEPROXY_PROBE_TIMEOUT_MS = 7_000

const state = (() => {
  const key = Symbol.for("opencode.warp-retry.state")
  const g = globalThis as Record<symbol, unknown>
  if (!g[key]) {
    g[key] = {
      inFlight: null as Promise<RotationResult> | null,
      auto: new Map<string, PendingAutoContinue>(),
      attempts: new Map<string, { count: number; at: number }>(),
    }
  }
  const current = g[key] as PluginState
  if (!(current.auto instanceof Map)) current.auto = new Map()
  if (!(current.attempts instanceof Map)) current.attempts = new Map()
  return current
})()

function envValue(...names: string[]) {
  for (const name of names) {
    const value = process.env[name]
    if (value) return value
  }
  return undefined
}

function resolveConfig(options: Options) {
  const logFile =
    options.logFile ??
    envValue("WARP_RETRY_LOG") ??
    `${homedir()}/.local/share/opentermuxcode/logs/retry-plugin.log`
  return {
    proxyUrl: options.proxyUrl ?? envValue("WARP_RETRY_PROXY") ?? DEFAULT_PROXY_URL,
    recycleCmd: options.recycleCmd ?? envValue("WARP_RETRY_RECYCLE_CMD") ?? null,
    recyclePath: options.recyclePath ?? envValue("WARP_RETRY_RECYCLE_PATH") ?? DEFAULT_RECYCLE_PATH,
    curl: options.curl ?? envValue("WARP_RETRY_CURL") ?? "curl",
    logFile,
    burntFile:
      options.burntFile ??
      envValue("WARP_RETRY_BURNT") ??
      `${dirname(dirname(logFile))}/run/pool/burnt`,
    retryDelayMs: options.retryDelayMs ?? DEFAULT_RETRY_DELAY_MS,
    maxRotations: Math.min(8, Math.max(1, options.maxRotations ?? DEFAULT_MAX_ROTATIONS)),
    maxAutoContinues: Math.min(
      20,
      Math.max(1, options.maxAutoContinues ?? DEFAULT_MAX_AUTO_CONTINUES),
    ),
    requireProxyEnv: options.requireProxyEnv ?? envValue("WARP_RETRY_REQUIRE_PROXY") !== "false",
  }
}

type Config = ReturnType<typeof resolveConfig>

function log(config: Config, message: string) {
  try {
    mkdirSync(dirname(config.logFile), { recursive: true })
    appendFileSync(config.logFile, `${new Date().toISOString()}  ${message}\n`, "utf8")
  } catch {
    // never break the retry
  }
}

function delay(ms: number) {
  return new Promise<void>((resolve) => setTimeout(resolve, ms))
}

function canon(ip: string | null | undefined): string | null {
  if (!ip) return null
  const s = ip.split("%")[0].trim().toLowerCase()
  if (!s) return null
  if (s.includes(".")) return s
  const parts = s.split("::")[0].split(":").filter(Boolean)
  while (parts.length < 4) parts.push("0")
  return `${parts.slice(0, 4).join(":")}::/64`
}

function nextResetEpochSec(nowSec = Math.floor(Date.now() / 1000)) {
  const sod = nowSec - (nowSec % 86400)
  let reset = sod + 3900 // daily free-quota reset ~01:05 UTC
  if (nowSec >= reset) reset += 86400
  return reset
}

function loadBurnt(config: Config): Map<string, number> {
  const map = new Map<string, number>()
  try {
    const now = Math.floor(Date.now() / 1000)
    for (const line of readFileSync(config.burntFile, "utf8").split(/\r?\n/)) {
      const m = /^(\S+)\s+(\d+)\s*$/.exec(line.trim())
      const c = m?.[1]
      const e = Number(m?.[2])
      if (c && e > now) map.set(c, e)
    }
  } catch {
    // no burnt file yet
  }
  return map
}

function saveBurnt(config: Config, map: Map<string, number>) {
  try {
    mkdirSync(dirname(config.burntFile), { recursive: true })
    const tmp = `${config.burntFile}.tmp.${process.pid}`
    const lines = [...map.entries()].slice(-500).map(([c, e]) => `${c} ${e}`)
    writeFileSync(tmp, lines.length ? `${lines.join("\n")}\n` : "", "utf8")
    renameSync(tmp, config.burntFile)
  } catch {
    // best effort
  }
}

function markBurnt(config: Config, ip: string | null | undefined) {
  const c = canon(ip)
  if (!c) return
  const map = loadBurnt(config)
  if (!map.has(c)) {
    map.set(c, nextResetEpochSec())
    saveBurnt(config, map)
    log(config, `burnt ${c} (from ${ip}) until daily reset`)
  }
}

function unburn(config: Config, ip: string | null | undefined) {
  const c = canon(ip)
  if (!c) return
  const map = loadBurnt(config)
  if (map.delete(c)) {
    saveBurnt(config, map)
    log(config, `clean response: unburnt ${c}`)
  }
}

function isBurnt(config: Config, ip: string | null | undefined) {
  const c = canon(ip)
  return c ? loadBurnt(config).has(c) : false
}

// Working-address memory for pacing: one epoch-second per line in
// run/pool/working (next to burnt), pruned to the last 3 days.
function workingPath(config: Config) {
  return `${dirname(config.burntFile)}/working`
}

function resetStartSec(nowSec = Math.floor(Date.now() / 1000)) {
  const sod = nowSec - (nowSec % 86400)
  let start = sod + 3900 // daily reset ~01:05 UTC
  if (nowSec < start) start -= 86400
  return start
}

function loadWorking(config: Config): number[] {
  const now = Math.floor(Date.now() / 1000)
  const floor = Math.max(resetStartSec(now), now - 3 * 86400)
  try {
    return readFileSync(workingPath(config), "utf8")
      .split(/\r?\n/)
      .map((line) => Number(line.trim()))
      .filter((n) => Number.isFinite(n) && n >= floor)
      .sort((a, b) => a - b)
  } catch {
    return []
  }
}

function noteWorking(config: Config) {
  const now = Math.floor(Date.now() / 1000)
  const list = loadWorking(config)
  list.push(now)
  try {
    mkdirSync(dirname(config.burntFile), { recursive: true })
    writeFileSync(workingPath(config), `${list.join("\n")}\n`, "utf8")
  } catch {
    // best effort: pacing is politeness, not correctness
  }
}

// Seconds until the next new address may be taken, 0 = take it now.
function paceWaitSec(config: Config): number {
  const list = loadWorking(config)
  if (!list.length) return 0
  let gap = 0
  for (const [count, secs] of PACE_STEPS) {
    if (list.length >= count) gap = Math.max(gap, secs)
  }
  if (!gap) return 0
  const until = list[list.length - 1] + gap - Math.floor(Date.now() / 1000)
  return until > 0 ? until : 0
}

// OpenHop ip_probe verdict, via the gateway instead of a throwaway chat:
// one tiny request through the candidate egress. 200 = works, 429 =
// spent (free limit), anything else = unknown (resume anyway).
async function probeEgress(
  config: Config,
  proxyUrl: string = config.proxyUrl,
  timeoutMs: number = PROBE_TIMEOUT_MS,
): Promise<"works" | "spent" | "unknown"> {
  const result = await run(
    config.curl,
    [
      "-sS",
      "-q",
      "-m",
      "20",
      "--proxy",
      proxyUrl,
      "-o",
      "/dev/null",
      "-w",
      "%{http_code}",
      "-X",
      "POST",
      GATEWAY_URL,
      "-H",
      "Authorization: Bearer public",
      "-H",
      "Content-Type: application/json",
      "-d",
      '{"model":"big-pickle","messages":[{"role":"user","content":"ok"}],"max_tokens":1}',
    ],
    timeoutMs,
  )
  const code = /(\d{3})\s*$/.exec(result.output)?.[1]
  if (code === "200") return "works"
  if (code === "429") return "spent"
  return "unknown"
}

function run(file: string, args: string[], timeout: number) {
  return new Promise<{ ok: boolean; output: string }>((resolve) => {
    execFile(file, args, { timeout }, (error, stdout, stderr) => {
      resolve({ ok: !error, output: `${stdout ?? ""}${stderr ?? ""}`.trim() })
    })
  })
}

function proxyMatches(proxyUrl: string) {
  try {
    const url = new URL(proxyUrl)
    const port = url.port || "80"
    const hostPort = `${url.hostname}:${port}`
    return ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"]
      .map((name) => process.env[name])
      .filter((value): value is string => Boolean(value))
      .some((value) => value.includes(hostPort))
  } catch {
    return false
  }
}

async function proxyTrace(
  config: Config,
  proxyUrl: string = config.proxyUrl,
  timeoutMs: number = TRACE_TIMEOUT_MS,
) {
  const result = await run(
    config.curl,
    ["-sS", "--max-time", "8", "--proxy", proxyUrl, "https://www.cloudflare.com/cdn-cgi/trace"],
    timeoutMs,
  )
  if (!result.ok) return { ready: false, ip: null as string | null }
  // Any egress with an IP counts: WARP reports warp=on, the Tor backup
  // reports warp=off but still returns an ip= line.
  const ip = /(^|\r?\n)ip=([^\r\n]+)/.exec(result.output)?.[2]?.trim() ?? null
  return { ready: Boolean(ip), ip }
}

function poolShPath(config: Config): string | null {
  const p = `${dirname(dirname(dirname(config.burntFile)))}/scripts/pool.sh`
  return existsSync(p) ? p : null
}

async function activateSlot(config: Config, slot: string): Promise<boolean> {
  const poolSh = poolShPath(config)
  if (!poolSh) {
    log(config, `activate ${slot}: pool.sh not found`)
    return false
  }
  const r = await run("bash", [poolSh, "activate", slot], 15_000)
  if (!r.ok) log(config, `activate ${slot} failed: ${r.output}`)
  return r.ok
}

// Ask Tor for a fresh circuit via its control port (cookie auth). Tor asks
// for at most one NEWNYM per 10s, so callers space the tries out.
// NEWNYM alone often keeps the same exit (Tor reuses circuits), so callers
// pass spent exits as ExcludeExitNodes — the same trick OpenHop uses.
function torNewnym(config: Config, excludes: string[] = []): Promise<boolean> {
  const dest = dirname(dirname(dirname(config.burntFile)))
  let cookie = ""
  try {
    // Tor's cookie file is 32 raw bytes, not hex text: hex-encode for AUTHENTICATE.
    cookie = readFileSync(`${dest}/var/tor/control_auth_cookie`).toString("hex")
  } catch {
    return Promise.resolve(false)
  }
  if (!cookie) return Promise.resolve(false)
  return new Promise((resolve) => {
    let settled = false
    let timer: ReturnType<typeof setTimeout> | undefined
    const done = (v: boolean) => {
      if (settled) return
      settled = true
      if (timer) clearTimeout(timer)
      resolve(v)
    }
    const sock = netConnect(TOR_CONTROL_PORT, "127.0.0.1")
    let buf = ""
    timer = setTimeout(() => {
      sock.destroy()
      done(false)
    }, 6_000)
    const wantOks = excludes.length ? 3 : 2
    sock.on("connect", () => {
      const setconf = excludes.length ? `SETCONF ExcludeExitNodes=${excludes.join(",")}\r\n` : ""
      sock.write(`AUTHENTICATE ${cookie}\r\n${setconf}SIGNAL NEWNYM\r\nQUIT\r\n`)
    })
    sock.on("data", (chunk) => {
      buf += chunk.toString()
      if ((buf.match(/250 OK/g) || []).length >= wantOks) {
        sock.end()
        done(true)
      }
    })
    sock.on("error", () => done(false))
    sock.on("close", () => done(buf.includes("250 OK")))
  })
}

// Fresh Tor circuits are free new egress IPs, no login. Hunt up to
// TOR_HUNT_TRIES circuits, proving each with the gateway probe before
// activating the tor slot.
async function torHunt(config: Config): Promise<{ ok: boolean; ip: string | null }> {
  // Seed the exclusion list with every burnt IPv4 exit, then grow it with
  // each exit this hunt proves spent, so NEWNYM cannot hand back a known
  // dead exit. Tor exits are IPv4, so only IPv4 canons belong here.
  const excludes = new Set<string>()
  for (const c of loadBurnt(config).keys()) {
    if (c.includes(".")) excludes.add(c)
  }
  let prevIp: string | null = null
  const first = await proxyTrace(config, TOR_PROXY_URL)
  if (first.ready && first.ip) {
    prevIp = first.ip
    excludes.add(first.ip)
  }
  for (let n = 1; n <= TOR_HUNT_TRIES; n++) {
    if (!(await torNewnym(config, [...excludes]))) {
      log(config, "tor hunt: NEWNYM failed (control port down?)")
      return { ok: false, ip: null }
    }
    // Poll until the exit actually changes (NEWNYM is not instant).
    let trace: Awaited<ReturnType<typeof proxyTrace>> = { ready: false, ip: null }
    for (let i = 0; i < 5; i++) {
      await delay(4_000)
      trace = await proxyTrace(config, TOR_PROXY_URL)
      if (trace.ready && trace.ip && trace.ip !== prevIp) break
    }
    if (!trace.ready || !trace.ip) {
      log(config, `tor hunt: circuit ${n} no egress yet`)
      await delay(6_000)
      continue
    }
    prevIp = trace.ip
    excludes.add(trace.ip)
    if (isBurnt(config, trace.ip)) {
      log(config, `tor hunt: circuit ${n} ${trace.ip} burnt; skipping`)
      await delay(6_000)
      continue
    }
    const verdict = await probeEgress(config, TOR_PROXY_URL, 15_000)
    if (verdict === "works") {
      noteWorking(config)
      if (await activateSlot(config, "tor")) {
        log(config, `tor hunt: ${trace.ip} works (circuit ${n})`)
        return { ok: true, ip: trace.ip }
      }
      log(config, "tor hunt: clean Tor egress but activate failed")
      return { ok: false, ip: null }
    }
    if (verdict === "spent") {
      log(config, `tor hunt: circuit ${n} ${trace.ip} spent`)
      markBurnt(config, trace.ip)
    } else {
      log(config, `tor hunt: circuit ${n} ${trace.ip} unknown`)
    }
    await delay(6_000)
  }
  log(config, `tor hunt: no clean circuit in ${TOR_HUNT_TRIES} tries`)
  return { ok: false, ip: null }
}

// Free public HTTP proxies from no-login lists: probe each candidate with
// the gateway probe; the first that answers gets stored in run/pool/freeproxy
// and activated through the router's freeproxy slot. Each gives a brand-new
// egress IP. HTTPS CONNECT is end-to-end (certs validated by curl).
async function freeproxyHunt(config: Config): Promise<{ ok: boolean; ip: string | null }> {
  const seen = new Set<string>()
  const candidates: string[] = []
  for (const [scheme, url] of FREEPROXY_LISTS) {
    const r = await run(config.curl, ["-sS", "-q", "-m", "20", "--noproxy", "*", url], 25_000)
    if (!r.ok) continue
    for (const line of r.output.split(/\r?\n/)) {
      const m = /^(\d{1,3}(?:\.\d{1,3}){3}:\d{2,5})$/.exec(line.trim())
      if (!m || seen.has(m[1])) continue
      seen.add(m[1])
      candidates.push(`${scheme}://${m[1]}`)
      if (candidates.length >= FREEPROXY_MAX_CANDIDATES) break
    }
    if (candidates.length >= FREEPROXY_MAX_CANDIDATES) break
  }
  log(config, `free-proxy hunt: ${candidates.length} candidate(s) from public lists`)
  for (const cand of candidates) {
    const verdict = await probeEgress(config, cand, FREEPROXY_PROBE_TIMEOUT_MS)
    if (verdict !== "works") continue
    const trace = await proxyTrace(config, cand)
    if (trace.ip && isBurnt(config, trace.ip)) {
      log(config, `free-proxy hunt: ${cand} egress ${trace.ip} burnt; skipping`)
      continue
    }
    try {
      mkdirSync(dirname(config.burntFile), { recursive: true })
      writeFileSync(`${dirname(config.burntFile)}/freeproxy`, `${cand}\n`, "utf8")
    } catch {
      continue
    }
    if (!(await activateSlot(config, "freeproxy"))) continue
    if (trace.ip) noteWorking(config)
    log(config, `free-proxy hunt: ${cand} works (egress ${trace.ip ?? "?"})`)
    return { ok: true, ip: trace.ip }
  }
  log(config, "free-proxy hunt: no clean proxy found")
  return { ok: false, ip: null }
}

async function rotate(config: Config): Promise<RotationResult> {
  const before = await proxyTrace(config)
  let previousIp = before.ip
  let lastIp = before.ip
  const origCanon = canon(before.ip)
  if (before.ip) markBurnt(config, before.ip)

  for (let attempt = 1; attempt <= config.maxRotations; attempt++) {
    // OpenHop pacing: too many working addresses today -> wait instead of
    // taking another shared address right away. The caller's persistent
    // retry schedules the next hop; nothing is resumed onto a spent IP.
    const pace = paceWaitSec(config)
    if (pace > 0) {
      log(
        config,
        `next new address in ~${Math.max(1, Math.ceil(pace / 60))} min (spreading use of the shared addresses)`,
      )
      break // fall through to the Tor / free-proxy hunts below
    }
    log(config, `free limit: switching tunnel pool exit (${attempt}/${config.maxRotations})`)
    // recycleCmd switches to the next warm exit, or waits for a refill when
    // every WARP/Tor exit is spent (can take a few minutes).
    const recycle = config.recycleCmd
      ? await run("bash", ["-c", config.recycleCmd], 245_000)
      : await run(
          config.curl,
          ["-sS", "-m", "12", "-X", "POST", `${config.proxyUrl}${config.recyclePath}`],
          15_000,
        )
    if (!recycle.ok) {
      log(config, `recycle failed: ${recycle.output}`)
      return { ok: false, changed: false, previousIp, ip: lastIp }
    }

    let trace: { ready: boolean; ip: string | null } = { ready: false, ip: null }
    for (let i = 0; i < TRACE_POLL_ATTEMPTS; i++) {
      await delay(TRACE_POLL_MS)
      trace = await proxyTrace(config)
      if (trace.ready) break
    }
    if (!trace.ready) {
      log(config, "proxy did not come back with an egress IP")
      return { ok: false, changed: false, previousIp, ip: null }
    }
    lastIp = trace.ip

    if (previousIp && trace.ip && trace.ip === previousIp && attempt < config.maxRotations) {
      log(config, `same egress ${trace.ip}; rotating again`)
      previousIp = trace.ip
      continue
    }

    const candCanon = canon(trace.ip)
    if (candCanon && isBurnt(config, trace.ip) && attempt < config.maxRotations) {
      log(config, `candidate ${trace.ip} (${candCanon}) burnt; rotating again`)
      previousIp = trace.ip
      continue
    }

    // OpenHop IP-test-first: prove this egress before any chat resumes.
    // Spent -> burn the canon and hop again (chats untouched); unknown ->
    // resume as before, so the probe can never do worse.
    const verdict = await probeEgress(config)
    if (verdict === "spent") {
      log(config, `ip test: ${trace.ip} spent; rotating again`)
      markBurnt(config, trace.ip)
      previousIp = trace.ip
      continue
    }
    if (verdict === "works") {
      noteWorking(config)
      log(config, `ip test: ${trace.ip} works`)
    } else {
      log(config, `ip test unknown for ${trace.ip ?? "?"}; resuming anyway`)
    }

    const changed = Boolean(trace.ip) && (!origCanon || candCanon !== origCanon)
    if (previousIp && trace.ip === previousIp) {
      log(config, `pool ready but egress did not change (${trace.ip ?? "?"})`)
    } else {
      log(config, `pool ready: ${previousIp ?? "?"} -> ${trace.ip ?? "?"}`)
    }
    await delay(SETTLE_MS)
    return { ok: true, changed, previousIp, ip: trace.ip }
  }
  // WARP pool spent: hunt fresh Tor circuits, then free public proxies.
  // Both are tested with the gateway probe before anything resumes.
  const tor = await torHunt(config)
  if (tor.ok) {
    await delay(SETTLE_MS)
    return {
      ok: true,
      changed: Boolean(tor.ip) && (!origCanon || canon(tor.ip) !== origCanon),
      previousIp,
      ip: tor.ip,
    }
  }
  const fp = await freeproxyHunt(config)
  if (fp.ok) {
    await delay(SETTLE_MS)
    return {
      ok: true,
      changed: Boolean(fp.ip) && (!origCanon || canon(fp.ip) !== origCanon),
      previousIp,
      ip: fp.ip,
    }
  }
  return { ok: false, changed: false, previousIp, ip: lastIp }
}

function ensureRotation(config: Config) {
  if (state.inFlight) return state.inFlight
  const task = rotate(config)
    .catch((error): RotationResult => {
      log(config, `rotation error: ${error instanceof Error ? error.message : String(error)}`)
      return { ok: false, changed: false, previousIp: null, ip: null }
    })
    .finally(() => {
      state.inFlight = null
    })
  state.inFlight = task
  return task
}

function isFreeLimit(error: { type?: string; message?: unknown }) {
  return (
    error.type === "provider.free-limit" ||
    error.type === "provider.quota" ||
    /free usage limit|free usage exceeded|usage exceeded|quota exceeded|rate.?limit|429|subscribe to/i.test(String(error.message ?? ""))
  )
}

function paceMs(count: number, config: Config) {
  if (count <= config.maxAutoContinues) return 5_000
  return PACE_LADDER_MS[Math.min(count - config.maxAutoContinues - 1, PACE_LADDER_MS.length - 1)]
}

function clearAuto(sessionID: string, expected?: PendingAutoContinue) {
  const cur = state.auto.get(sessionID)
  if (expected && cur !== expected) return
  if (cur?.timer) clearTimeout(cur.timer)
  state.auto.delete(sessionID)
}

// OpenHop-style: a failed hop never ends the episode. Keep the pending
// continue alive and hop again after a pacing wait, until a clean egress
// answers or the user cancels (prompt/interrupt/delete clears it).
function scheduleRetry(
  ctx: any,
  config: Config,
  sessionID: string,
  pending: PendingAutoContinue,
  reason: string,
) {
  if (state.auto.get(sessionID) !== pending) return
  pending.stage = "rotating"
  const count = (state.attempts.get(sessionID)?.count ?? pending.attempts) + 1
  state.attempts.set(sessionID, { count, at: Date.now() })
  pending.attempts = count
  const waitMs = paceMs(count, config)
  log(
    config,
    `auto-continue: ${sessionID} ${reason}; persistent hop retry ${count} in ${Math.max(1, Math.round(waitMs / 1000))}s`,
  )
  if (pending.timer) clearTimeout(pending.timer)
  pending.timer = setTimeout(() => {
    void autoContinue(ctx, config, sessionID)
  }, waitMs)
  ;(pending.timer as { unref?: () => void }).unref?.()
}

async function autoContinue(ctx: any, config: Config, sessionID: string) {
  const pending = state.auto.get(sessionID)
  if (!pending || pending.stage !== "rotating") return
  const result = await ensureRotation(config)
  // A new execution started or the user replied while we were rotating.
  if (state.auto.get(sessionID) !== pending) {
    log(config, `auto-continue: ${sessionID} superseded while rotating; skipped`)
    return
  }
  if (!result.ok) {
    scheduleRetry(ctx, config, sessionID, pending, "rotation failed; not continuing yet")
    return
  }
  if (!result.changed) {
    scheduleRetry(
      ctx,
      config,
      sessionID,
      pending,
      `egress IP did not change (${result.ip ?? "?"})`,
    )
    return
  }
  if (isBurnt(config, result.ip)) {
    scheduleRetry(ctx, config, sessionID, pending, `egress ${result.ip} still burnt`)
    return
  }

  pending.stage = "continuing"
  try {
    await ctx.session.synthetic({
      sessionID,
      text: AUTO_CONTINUE_TEXT,
      description: "Continue after IP rotation",
      metadata: {
        source: "otc-auto-continue",
        previousIp: result.previousIp,
        ip: result.ip,
      },
    })
    clearAuto(sessionID, pending)
    log(
      config,
      `auto-continue: ${sessionID} resumed on new egress ${result.previousIp ?? "?"} -> ${result.ip ?? "?"} (try ${pending.attempts})`,
    )
  } catch (error) {
    log(
      config,
      `auto-continue: synthetic failed for ${sessionID}: ${error instanceof Error ? error.message : String(error)}`,
    )
    scheduleRetry(ctx, config, sessionID, pending, "synthetic send failed")
  }
}

function scheduleAutoContinue(ctx: any, config: Config, sessionID: string) {
  const existing = state.auto.get(sessionID)
  if (existing?.stage === "rotating") return
  clearAuto(sessionID)
  const record = state.attempts.get(sessionID) ?? { count: 0, at: Date.now() }
  record.count += 1
  record.at = Date.now()
  state.attempts.set(sessionID, record)
  const pending: PendingAutoContinue = { stage: "rotating", attempts: record.count }
  state.auto.set(sessionID, pending)
  const waitMs = paceMs(record.count, config)
  if (waitMs > 5_000) {
    // OpenHop-style: never give up and wait for a new prompt. Pace the next
    // hop (1m/5m/15m) and keep trying until a clean egress answers.
    log(
      config,
      `free limit ended session ${sessionID}; auto-continue ${record.count} pacing ${Math.round(waitMs / 1000)}s then hop to a clean egress`,
    )
    pending.timer = setTimeout(() => {
      void autoContinue(ctx, config, sessionID)
    }, waitMs)
    ;(pending.timer as { unref?: () => void }).unref?.()
    return
  }
  log(
    config,
    `free limit ended session ${sessionID}; auto-continue ${record.count}/${config.maxAutoContinues} after IP change`,
  )
  void autoContinue(ctx, config, sessionID).catch((error) => {
    log(
      config,
      `auto-continue: error for ${sessionID}: ${error instanceof Error ? error.message : String(error)}`,
    )
    const p = state.auto.get(sessionID)
    if (p) scheduleRetry(ctx, config, sessionID, p, "unexpected error")
  })
}

function handleEvent(ctx: any, config: Config, event: any) {
  const data = event?.data ?? {}
  const sessionID = typeof data.sessionID === "string" ? data.sessionID : ""
  if (!sessionID) return

  switch (event?.type) {
    case "session.execution.failed": {
      const error = data.error ?? {}
      if (isFreeLimit(error)) {
        scheduleAutoContinue(ctx, config, sessionID)
      } else {
        clearAuto(sessionID)
        state.attempts.delete(sessionID)
      }
      break
    }
    case "session.execution.succeeded":
      clearAuto(sessionID)
      state.attempts.delete(sessionID)
      // Clean response: current egress has quota, clear its burnt mark.
      void proxyTrace(config)
        .then((t) => {
          if (t.ip) unburn(config, t.ip)
        })
        .catch(() => {})
      break
    case "session.execution.interrupted": {
      const hadAuto = state.auto.has(sessionID)
      clearAuto(sessionID)
      if (hadAuto) log(config, `auto-continue: ${sessionID} interrupted; skipped`)
      state.attempts.delete(sessionID)
      }
      break
    case "session.execution.started": {
      const pending = state.auto.get(sessionID)
      if (pending?.stage === "rotating") {
        clearAuto(sessionID)
        log(config, `auto-continue: ${sessionID} started again before IP rotation; skipped`)
      }
      break
    }
    case "session.inbox.enqueued":
      if (data.item?.type === "user") {
        {
          const hadAuto = state.auto.has(sessionID)
          clearAuto(sessionID)
          if (hadAuto) log(config, `auto-continue: ${sessionID} cancelled by user prompt`)
        }
        state.attempts.delete(sessionID)
      }
      break
    case "session.deleted":
      clearAuto(sessionID)
      state.attempts.delete(sessionID)
      break
  }
}

export default Plugin.define({
  id: "opentermuxcode-warp-retry",
  async setup(ctx: any) {
    const options = (ctx.options ?? {}) as Options
    const config = resolveConfig(options)

    if (config.requireProxyEnv && !proxyMatches(config.proxyUrl)) {
      log(config, `no proxy env matches ${config.proxyUrl}; auto-retry disabled`)
      return
    }
    log(
      config,
      `plugin loaded; free-limit -> ${config.recycleCmd ? "recycleCmd" : "/recycle"} -> retry + persistent openhop-style hop until clean egress (fast tries ${config.maxAutoContinues}, then pacing; burnt: ${config.burntFile})`,
    )

    await ctx.session.hook("retry", async (event: any) => {
      if (!isFreeLimit(event.error)) return
      log(config, `free limit on attempt ${event.attempt}; rotating`)
      const result = await ensureRotation(config)
      if (!result.ok) {
        log(config, "rotation not ready; letting the original error surface")
        return
      }
      if (isBurnt(config, result.ip)) {
        log(config, "no clean egress (burnt until daily reset); letting the original error surface")
        return
      }
      event.decision = { retry: true, delay: config.retryDelayMs }
    })

    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({
          types: [
            "session.execution.started",
            "session.execution.failed",
            "session.execution.succeeded",
            "session.execution.interrupted",
            "session.inbox.enqueued",
            "session.deleted",
          ],
        })) {
          try {
            handleEvent(ctx, config, event)
          } catch (error) {
            log(config, `event handler error: ${error instanceof Error ? error.message : String(error)}`)
          }
        }
      } catch (error) {
        log(config, `event subscription ended: ${error instanceof Error ? error.message : String(error)}`)
      }
    })()
  },
})
