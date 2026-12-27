#!/usr/bin/env python3
"""otc-hop — panel para los Termux (moto-e5 / galaxy-j4) de OpenTermuxCode.

Lee los hosts de %USERPROFILE%\\.config\\opencode\\ssh_hosts.json (el mismo
archivo que usa el MCP ssh-pcs). En la UI solo se ven los nombres de los
hosts; las contraseñas quedan en memoria y nunca se imprimen.

Acciones remotas (todo vía paramiko en un hilo, sin bloquear la ventana):
- Estado: pool.sh status (slots, burnt local y entradas turbo compartidas) + trace
- Siguiente egress: pool.sh next  (OJO: quema el egress actual)
- Sync turbo ahora: turbo-sync.sh sync force + status
- Logs: tail del plugin de retry y del pool
- Reiniciar servicio OpenCode (desacoplado, como warp-guard)
"""
import json
import os
import queue
import threading
import tkinter as tk
from tkinter import messagebox, ttk

try:
    import paramiko
except ImportError:  # pragma: no cover
    paramiko = None

HOSTS_FILE = os.path.join(os.path.expanduser("~"), ".config", "opencode", "ssh_hosts.json")
DEST = "$HOME/.local/share/opentermuxcode"
REMOTE_TIMEOUT = 260  # pool.sh next puede tardar hasta ~200s


def load_hosts():
    try:
        with open(HOSTS_FILE, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except Exception:
        return {}
    hosts = data.get("hosts", data) if isinstance(data, dict) else {}
    return {k: v for k, v in hosts.items() if isinstance(v, dict)}


def host_field(entry, *names, default=None):
    for name in names:
        if entry.get(name):
            return entry[name]
    return default


class OtHopApp(tk.Tk):
    def __init__(self):
        super().__init__()
        self.title("otc-hop — OpenTermuxCode")
        self.geometry("860x560")
        self.hosts = load_hosts()
        self.outq = queue.Queue()
        self.busy = False

        top = ttk.Frame(self, padding=8)
        top.pack(fill="x")
        ttk.Label(top, text="Host:").pack(side="left")
        self.host_var = tk.StringVar()
        names = [n for n in ("moto-e5", "galaxy-j4", "galaxy-j4-lan") if n in self.hosts]
        names += [n for n in self.hosts if n not in names]
        self.combo = ttk.Combobox(top, textvariable=self.host_var, values=names, state="readonly", width=22)
        self.combo.pack(side="left", padx=6)
        if names:
            self.host_var.set(names[0])
        self.status_var = tk.StringVar(value="listo")
        ttk.Label(top, textvariable=self.status_var).pack(side="left", padx=10)

        bar = ttk.Frame(self, padding=8)
        bar.pack(fill="x")
        self.buttons = []
        for label, cmd, confirm in (
            ("Estado", self.cmd_estado, False),
            ("Siguiente egress", self.cmd_next, True),
            ("Sync turbo ahora", self.cmd_sync, False),
            ("Logs", self.cmd_logs, False),
            ("Reiniciar servicio", self.cmd_restart, True),
        ):
            btn = ttk.Button(bar, text=label, command=lambda c=cmd, cf=confirm: self.run_remote(c, cf))
            btn.pack(side="left", padx=3)
            self.buttons.append(btn)

        self.out = tk.Text(self, wrap="word", font=("Consolas", 10))
        self.out.pack(fill="both", expand=True, padx=8, pady=6)
        ttk.Label(
            self,
            text="Nota: «Siguiente egress» quema el egress actual (queda en la lista burnt/turbo hasta el reset ~01:05 UTC).",
            padding=6,
        ).pack(fill="x")

        self.append(f"Hosts cargados desde {HOSTS_FILE}\n")
        self.after(150, self.pump)

    # -- salida / estado -------------------------------------------------
    def append(self, text):
        self.out.insert("end", text)
        self.out.see("end")

    def pump(self):
        try:
            while True:
                kind, text = self.outq.get_nowait()
                if kind == "out":
                    self.append(text)
                elif kind == "done":
                    self.busy = False
                    for b in self.buttons:
                        b.state(["!disabled"])
                    self.combo.state(["!disabled"])
                    self.status_var.set("listo")
                elif kind == "err":
                    self.append(text)
        except queue.Empty:
            pass
        self.after(150, self.pump)

    # -- comandos remotos ------------------------------------------------
    def cmd_estado(self):
        return (
            f"echo '== pool status =='; bash {DEST}/scripts/pool.sh status; "
            f"echo '== trace (router) =='; "
            f"curl -sS --noproxy '' -m 8 -x http://127.0.0.1:8789 https://www.cloudflare.com/cdn-cgi/trace 2>/dev/null | grep -E '^(ip|warp|colo|loc)='; "
            f"echo '== turbo.state =='; cat {DEST}/run/pool/turbo.state 2>/dev/null || echo '(sin sync todavia)'"
        )

    def cmd_next(self):
        return f"bash {DEST}/scripts/pool.sh next"

    def cmd_sync(self):
        return (
            f"bash {DEST}/scripts/turbo-sync.sh sync force; echo '== status =='; "
            f"bash {DEST}/scripts/pool.sh status"
        )

    def cmd_logs(self):
        return (
            f"echo '== retry-plugin.log =='; tail -n 40 {DEST}/logs/retry-plugin.log 2>/dev/null; "
            f"echo '== pool.log =='; tail -n 40 {DEST}/logs/pool.log 2>/dev/null"
        )

    def cmd_restart(self):
        return (
            f"nohup bash -c \"OC_MENU_SKIP=1 OTC_MENU_SKIP=1 timeout 150 "
            f"$HOME/.local/bin/opencode service restart\" > {DEST}/logs/service-restart.log 2>&1 & "
            f"echo restart_started"
        )

    def run_remote(self, build_cmd, confirm):
        if self.busy:
            return
        name = self.host_var.get()
        entry = self.hosts.get(name)
        if not entry:
            messagebox.showwarning("otc-hop", f"No hay host seleccionado ({name}).")
            return
        if paramiko is None:
            messagebox.showerror("otc-hop", "Falta paramiko: pip install paramiko")
            return
        if confirm and not messagebox.askyesno(
            "otc-hop", f"¿Seguro? Esto afecta solo a {name} (Termux)."
        ):
            return
        self.busy = True
        for b in self.buttons:
            b.state(["disabled"])
        self.combo.state(["disabled"])
        self.status_var.set(f"trabajando en {name}…")
        inner = build_cmd()
        self.append(f"\n$ [{name}] {inner}\n")
        threading.Thread(target=self._worker, args=(name, entry, inner), daemon=True).start()

    def _worker(self, name, entry, inner):
        client = paramiko.SSHClient()
        client.set_missing_host_key_policy(paramiko.AutoAddPolicy())
        try:
            client.connect(
                hostname=host_field(entry, "host", "hostname", "ip"),
                port=int(host_field(entry, "port", default=22)),
                username=host_field(entry, "user", "username"),
                password=host_field(entry, "password", "pass"),
                look_for_keys=False,
                allow_agent=False,
                timeout=20,
                banner_timeout=20,
                auth_timeout=20,
            )
            _stdin, stdout, stderr = client.exec_command(f"bash -lc '{inner}'", timeout=REMOTE_TIMEOUT)
            channel = stdout.channel
            channel.settimeout(REMOTE_TIMEOUT)
            while True:
                chunk = stdout.read(4096)
                if not chunk:
                    break
                self.outq.put(("out", chunk.decode("utf-8", "replace")))
            err = stderr.read().decode("utf-8", "replace")
            if err.strip():
                self.outq.put(("out", f"[stderr] {err}\n"))
            self.outq.put(("out", f"[fin] rc={channel.recv_exit_status()}\n"))
        except Exception as exc:  # nunca incluir credenciales en el error
            self.outq.put(("out", f"[error] no se pudo ejecutar en {name}: {exc.__class__.__name__}: {exc}\n"))
        finally:
            client.close()
            self.outq.put(("done", ""))


if __name__ == "__main__":
    OtHopApp().mainloop()
