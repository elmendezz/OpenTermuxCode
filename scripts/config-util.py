#!/usr/bin/env python3
"""Small JSONC-aware editor for opencode's config (opencode.json / .jsonc).

Usage:
  config-util.py v2-add <cfg> <plugin_dir> <proxy_url> [recycle_cmd]
  config-util.py v2-remove <cfg> <plugin_dir>
  config-util.py v1-compaction <cfg>

Prints: changed <backup> | unchanged | skipped <reason>
Adapted from sagarxmodder/opencode-unlimited-termux (MIT); adds recycleCmd.
"""
import json
import os
import sys
import time

PLUGIN_PACKAGE = "opencode-warp-retry"


def strip_jsonc(text):
    # remove comments outside strings
    out = []
    i, n, in_str, esc = 0, len(text), False, False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            out.append(c)
            i += 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "/":
            while i < n and text[i] not in "\r\n":
                i += 1
            continue
        if c == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
            continue
        out.append(c)
        i += 1
    s = "".join(out)
    # remove trailing commas before } or ]
    res = []
    i, n, in_str, esc = 0, len(s), False, False
    while i < n:
        c = s[i]
        if in_str:
            res.append(c)
            if esc:
                esc = False
            elif c == "\\":
                esc = True
            elif c == '"':
                in_str = False
            i += 1
            continue
        if c == '"':
            in_str = True
            res.append(c)
            i += 1
            continue
        if c == ",":
            j = i + 1
            while j < n and s[j] in " \t\r\n":
                j += 1
            if j < n and s[j] in "}]":
                i += 1
                continue
        res.append(c)
        i += 1
    return "".join(res)


def load(cfg):
    if not os.path.exists(cfg):
        return {}, False, False
    with open(cfg, "r", encoding="utf-8") as f:
        text = f.read()
    normalized = False
    try:
        data = json.loads(text)
    except ValueError:
        data = json.loads(strip_jsonc(text))
        normalized = True
    if not isinstance(data, dict):
        raise ValueError("config root is not a JSON object")
    return data, normalized, True


def save(cfg, data, existed):
    backup = None
    if existed:
        backup = "%s.bak.%s-%s" % (cfg, time.strftime("%Y%m%d%H%M%S"), os.getpid())
        with open(cfg, "rb") as src, open(backup, "wb") as dst:
            dst.write(src.read())
    d = os.path.dirname(os.path.abspath(cfg))
    if d:
        os.makedirs(d, exist_ok=True)
    with open(cfg, "w", encoding="utf-8", newline="\n") as f:
        json.dump(data, f, indent=2, ensure_ascii=False)
        f.write("\n")
    return backup


def find_plugin(plugins, package):
    for p in plugins:
        if isinstance(p, dict) and p.get("package") == package:
            return p
        if p == package:
            return p
    return None


def cmd_v2_add(cfg, argv):
    if len(argv) < 2:
        return "skipped missing-args"
    plugin_dir, proxy = argv[0], argv[1]
    recycle_cmd = argv[2] if len(argv) > 2 and argv[2] else None
    data, normalized, existed = load(cfg)
    changed = False
    plugins = data.get("plugins")
    if not isinstance(plugins, list):
        plugins = []
        data["plugins"] = plugins
        changed = True
    entry = find_plugin(plugins, plugin_dir)
    if not isinstance(entry, dict):
        if entry is not None:
            plugins.remove(entry)
        entry = {"package": plugin_dir, "options": {}}
        plugins.append(entry)
        changed = True
    opts = entry.get("options")
    if not isinstance(opts, dict):
        opts = {}
        entry["options"] = opts
        changed = True
    if opts.get("proxyUrl") != proxy:
        opts["proxyUrl"] = proxy
        changed = True
    if recycle_cmd is not None and opts.get("recycleCmd") != recycle_cmd:
        opts["recycleCmd"] = recycle_cmd
        changed = True
    if not changed:
        return "unchanged"
    backup = save(cfg, data, existed)
    return "changed %s%s" % (backup or "(new file)", " (jsonc normalized)" if normalized else "")


def cmd_v2_remove(cfg, argv):
    if not argv:
        return "skipped missing-args"
    plugin_dir = argv[0]
    if not os.path.exists(cfg):
        return "skipped no-config"
    data, normalized, existed = load(cfg)
    plugins = data.get("plugins")
    if not isinstance(plugins, list):
        return "unchanged"
    kept = [
        p
        for p in plugins
        if not (
            isinstance(p, dict)
            and (p.get("package") == plugin_dir or p.get("package") == PLUGIN_PACKAGE)
        )
    ]
    if len(kept) == len(plugins):
        return "unchanged"
    if kept:
        data["plugins"] = kept
    else:
        data.pop("plugins", None)
    backup = save(cfg, data, existed)
    return "changed %s%s" % (backup or "(new file)", " (jsonc normalized)" if normalized else "")


def cmd_v1_compaction(cfg):
    data, normalized, existed = load(cfg)
    changed = False
    if "plugins" in data:
        data.pop("plugins", None)
        changed = True
    comp = data.get("compaction")
    if not isinstance(comp, dict):
        comp = {}
        data["compaction"] = comp
        changed = True
    if comp.get("auto") is not True:
        comp["auto"] = True
        changed = True
    if "prune" not in comp:
        comp["prune"] = True
        changed = True
    if not changed:
        return "unchanged"
    backup = save(cfg, data, existed)
    return "changed %s%s" % (backup or "(new file)", " (jsonc normalized)" if normalized else "")


def main():
    if len(sys.argv) < 3:
        print("usage: config-util.py <v2-add|v2-remove|v1-compaction> <cfg> [args...]")
        return 2
    cmd, cfg, argv = sys.argv[1], sys.argv[2], sys.argv[3:]
    try:
        if cmd == "v2-add":
            res = cmd_v2_add(cfg, argv)
        elif cmd == "v2-remove":
            res = cmd_v2_remove(cfg, argv)
        elif cmd == "v1-compaction":
            res = cmd_v1_compaction(cfg)
        else:
            res = "skipped unknown-command"
    except Exception as exc:  # keep the installer running; report the reason
        res = "skipped %s" % exc
    print(res)
    return 0 if not res.startswith("skipped") else 1


if __name__ == "__main__":
    sys.exit(main())
