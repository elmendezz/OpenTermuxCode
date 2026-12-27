#!/usr/bin/env node
// OpenTermuxCode: fail-closed local proxy router for the WARP/Tor pool.
// Listens on 127.0.0.1:<port> and forwards every connection to the tunnel
// named in the active-slot file. When that slot changes it drops all open
// sockets so the next request leaves through the new exit. Without a usable
// active slot it answers 502; it never connects anywhere else.
import net from "node:net"
import fs from "node:fs"

const args = {}
for (let i = 2; i < process.argv.length; i += 2) args[process.argv[i]] = process.argv[i + 1]
const listen = args["--listen"] || "127.0.0.1:8789"
const stateFile = args["--state"] || ""
const logFile = args["--log"] || ""
const slots = new Map()
for (const item of (args["--slots"] || "w1=8790,w2=8791,w3=8792,tor=19050").split(",")) {
  const [name, port] = item.split("=")
  if (name && port) slots.set(name, Number(port))
}
const freeproxyFile = args["--freeproxy-file"] || ""
const [host, port] = listen.split(":")
const MAX_HEAD = 65536
const SWITCH_CLOSE_DELAY_MS = 30

function log(msg) {
  const line = `[${new Date().toISOString()}] ${msg}\n`
  if (logFile) {
    try {
      fs.appendFileSync(logFile, line)
    } catch {}
  }
}

function readActive() {
  if (!stateFile) return ""
  try {
    return fs.readFileSync(stateFile, "utf8").trim()
  } catch {
    return ""
  }
}

// Dynamic free-proxy slot: file holds one "host:port" or "http://host:port"
// line naming a public HTTP proxy (free, no-login lists). HTTPS CONNECT is
// forwarded end-to-end, so the proxy sees metadata only, never plaintext.
function readFreeproxy() {
  if (!freeproxyFile) return null
  let raw = ""
  try {
    raw = fs.readFileSync(freeproxyFile, "utf8").trim()
  } catch {
    return null
  }
  let scheme = "http"
  let host = ""
  let port = ""
  const withScheme = /^([a-z0-9]+):\/\/\[?([^\s:\]/]+)\]?:(\d+)$/.exec(raw)
  const bare = withScheme ? null : /^([^\s:]+):(\d+)$/.exec(raw)
  if (withScheme) {
    scheme = withScheme[1].toLowerCase()
    host = withScheme[2]
    port = withScheme[3]
  } else if (bare) {
    host = bare[1]
    port = bare[2]
  } else {
    return null
  }
  if (scheme !== "http" || !host || !port) return null
  return { host, port: Number(port), key: `${host}:${port}` }
}

let active = ""
let activeKey = ""

// Every tracked socket pair; destroyed when the active slot changes.
const conns = new Set()
function track(pair) {
  conns.add(pair)
}
function untrack(pair) {
  conns.delete(pair)
}

function dropAll(reason) {
  if (!conns.size) return
  log(`dropping ${conns.size} open connection(s): ${reason}`)
  for (const pair of [...conns]) {
    conns.delete(pair)
    try {
      pair.client.destroy()
    } catch {}
    try {
      pair.upstream.destroy()
    } catch {}
  }
}

let refreshTimer = null
function refreshActive(force) {
  const next = readActive()
  if (refreshTimer) {
    clearTimeout(refreshTimer)
    refreshTimer = null
  }
  const fpKey = next === "freeproxy" ? readFreeproxy()?.key || "none" : ""
  const nextKey = `${next}@${fpKey}`
  if (nextKey === activeKey) return active
  const prev = active
  active = next
  activeKey = nextKey
  log(`active slot: ${prev || "(none)"} -> ${active || "(none)"}`)
  // Small delay so the switch is logged before old sockets are cut.
  if (conns.size) {
    refreshTimer = setTimeout(() => dropAll(`active slot ${prev || "(none)"} -> ${active || "(none)"}`), SWITCH_CLOSE_DELAY_MS)
  }
  return active
}

function badGateway(client, extra) {
  try {
    client.end(
      "HTTP/1.1 502 Bad Gateway\r\nContent-Type: text/plain\r\nContent-Length: " +
        Buffer.byteLength(extra || "no tunnel available\n") +
        "\r\nConnection: close\r\n\r\n" +
        (extra || "no tunnel available\n"),
    )
  } catch {}
}

const server = net.createServer((client) => {
  client.setNoDelay(true)
  let buf = Buffer.alloc(0)
  let pair = { client, upstream: null }
  track(pair)
  const cleanup = () => {
    untrack(pair)
    try {
      client.destroy()
    } catch {}
    try {
      pair.upstream?.destroy()
    } catch {}
  }
  const timer = setTimeout(() => {
    badGateway(client, "request header timeout\n")
    cleanup()
  }, 15000)

  const onData = (chunk) => {
    buf = Buffer.concat([buf, chunk])
    const idx = buf.indexOf("\r\n\r\n")
    if (idx < 0) {
      if (buf.length > MAX_HEAD) {
        clearTimeout(timer)
        badGateway(client, "request header too large\n")
        cleanup()
      }
      return
    }
    clearTimeout(timer)
    client.removeListener("data", onData)
    client.pause()

    const head = buf.subarray(0, idx + 4)
    const rest = buf.subarray(idx + 4)
    const firstLine = head.toString("latin1").split("\r\n")[0] || ""
    const [method, target] = firstLine.split(" ")
    const isConnect = method === "CONNECT"

    const slot = refreshActive(false)
    let upstreamHost = "127.0.0.1"
    let upstreamPort = slots.get(slot)
    if (slot === "freeproxy") {
      const fp = readFreeproxy()
      if (!fp) {
        badGateway(client, "no free proxy available\n")
        cleanup()
        return
      }
      upstreamHost = fp.host
      upstreamPort = fp.port
    }
    if (!upstreamPort) {
      badGateway(client, "no tunnel available\n")
      cleanup()
      return
    }

    const upstream = net.connect(upstreamPort, upstreamHost)
    pair.upstream = upstream
    upstream.setNoDelay(true)
    let connected = false

    upstream.on("connect", () => {
      connected = true
      // The upstream HTTP proxy answers CONNECT itself; just forward bytes.
      upstream.write(head)
      if (!isConnect && rest.length) upstream.write(rest)
      client.pipe(upstream)
      upstream.pipe(client)
      client.resume()
    })
    upstream.on("data", () => {}) // data flows through pipe after connect
    upstream.on("error", (err) => {
      if (!connected) {
        log(`upstream ${slot} error: ${err.code || err.message}`)
        if (!client.destroyed) badGateway(client, "tunnel unreachable\n")
      }
      cleanup()
    })
    upstream.on("close", cleanup)
    client.on("close", cleanup)
    client.on("error", cleanup)
  }

  client.on("data", onData)
  client.on("error", cleanup)
  client.on("close", cleanup)
  client.on("end", cleanup)
})

// Force half-open sockets to die on switch even if they are mid-tunnel.
setInterval(() => refreshActive(false), 250).unref()

server.on("error", (err) => {
  log(`router error: ${err.code || err.message}`)
  console.error(`pool-router: ${err.message}`)
  process.exit(1)
})

server.listen(Number(port), host, () => {
  active = readActive()
  activeKey = `${active}@${active === "freeproxy" ? readFreeproxy()?.key || "none" : ""}`
  log(`router listening on http://${host}:${port} (active: ${active || "none"})`)
})

for (const sig of ["SIGINT", "SIGTERM"]) {
  process.on(sig, () => {
    server.close(() => process.exit(0))
    setTimeout(() => process.exit(0), 500)
  })
}
