# OpenTermuxCode

**OpenCode + túnel WARP para Termux — ARM de 32 y 64 bits. Sin root.**

[English](README.md) | [Español](README.es.md)

OpenTermuxCode instala OpenCode listo para usar en Android/Termux: OpenCode
nativo para tu arquitectura, un proxy local de Cloudflare WARP, rotación de
salida y reintento automático al tocar límites de modelos gratuitos, lanzadores,
un menú bilingüe y auto-arranque al encender (opcional).

## Características

- **ARM de 32 y 64 bits**: detecta `aarch64`, `armv7l` y `armv8l` correctamente
  e instala la build nativa de OpenCode que corresponde.
- **Túnel WARP sin root**: proxy HTTP local en `127.0.0.1:8789` (`usque`
  estático en ARM de 32 bits, `warp-minimal` en 64 bits).
- **Carril unlimited**: ante un límite de modelo gratuito (cuota / 429 / 5xx)
  rota la salida WARP (/64) y reintenta automáticamente (plugin de reintento +
  guard en segundo plano).
- **Bilingüe**: English y español, cambiable en cualquier momento.
- **Lanzadores + menú**: `opencode` (shim), menú `otc` / `oc`, `otc-doctor`,
  `otc-hop`, … añadidos al PATH en bash y fish.
- **Auto-arranque**: instala un script de Termux:Boot.

## Requisitos

- Termux (desde F-Droid) en Android 7+ (API 24+) para ARM de 32 bits y
  Android 9+ (API 28+) para ARM de 64 bits.
- ARM 64 bits: OpenCode v2 nativo (se instala automáticamente desde el release
  upstream; no necesita Node.js).
- ARM 32 bits: Node.js >= 26.4 con `--experimental-ffi` (para la TUI de
  OpenCode) y `ripgrep`; se instalan automáticamente con `pkg`.
- ~300 MB libres, `curl`, salida UDP 443 (Cloudflare WARP).
- Opcional: [Termux:Boot](https://f-droid.org/packages/com.termux.boot/) para
  el auto-arranque.

## Instalación

```sh
curl -fsSL https://raw.githubusercontent.com/elmendezz/OpenTermuxCode/main/get.sh | bash
```

Con opciones:

```sh
curl -fsSL https://raw.githubusercontent.com/elmendezz/OpenTermuxCode/main/get.sh | bash -s -- --lang es
```

| Opción | Significado |
|---|---|
| `--lang es\|en` | Idioma de la interfaz (también se pregunta la primera vez / se detecta de `LANG`) |
| `--backend usque\|minimal` | Forzar backend WARP (por defecto: `usque` en ARM 32 bits, `minimal` en el resto) |
| `--no-opencode` | No instalar OpenCode |
| `--no-tunnel` | Instalar archivos sin iniciar el túnel |

Variables: `OUC_WARP_DEST` (directorio de runtime, por defecto
`~/.local/share/opentermuxcode`), `OUC_WARP_PROXY`, `OUC_WARP_BACKEND`,
`OTC_LANG`.

Después de instalar: `source ~/.bashrc` y ejecuta `opencode` (o `otc` para el
menú).

## Comandos

| Comando | Para qué sirve |
|---|---|
| `opencode` | Shim lanzador: sin argumentos y en TTY abre el menú; si no, ejecuta OpenCode a través del túnel (`opencode run …`) |
| `otc` / `oc` | Menú interactivo |
| `otc-hop` | Rotar la IP de salida WARP |
| `otc-start` / `otc-stop` | Iniciar / detener túnel + guard |
| `otc-doctor` | Diagnóstico completo |
| `otc-upgrade` | Actualizar el binario del backend WARP |
| `otc-lang es\|en` | Cambiar idioma |
| `otc-uninstall` | Desinstalar OpenTermuxCode (OpenCode y tu config se conservan) |

## Auto-arranque (Termux:Boot)

Al instalar en Termux, el instalador crea `~/.termux/boot/opentermuxcode.sh`
(toma wake lock e inicia el túnel al encender). Para que funcione:

1. Instala **Termux:Boot** desde F-Droid.
2. Ábrela una vez después de instalarla (y permite batería sin restricciones
   para Termux si tu ROM lo pide).

Log de arranque: `~/.local/share/opentermuxcode/logs/boot.log`.

## Cómo funciona

```
opencode -> HTTPS_PROXY http://127.0.0.1:8789 -> usque / warp-minimal -> Cloudflare WARP
```

- El shim siempre apunta OpenCode al router proxy local (`127.0.0.1:8789`,
  fail-closed): si no hay túnel, OpenCode falla y el túnel se auto-repara en
  segundo plano. Nunca cae a la conexión directa.
- En ARM/Termux (`usque`) el router va delante de un pool: 3 túneles WARP
  calientes en los puertos internos 8790–8792 más un Tor dedicado de respaldo
  en 19050 (tu Tor propio del 9050 no se toca). Ante un error de límite
  gratuito, la salida activa se marca agotada y entra la siguiente caliente
  (~1 s); la agotada se reinicia y se recarga en segundo plano con una IP
  nueva, sin fin. Tor se usa solo cuando todos los WARP están agotados, y si
  nada sirve el reintento espera hasta que algún túnel tenga IP válida.
- Al arrancar, el script de Termux:Boot espera la red, levanta el pool e inicia
  el servidor en segundo plano de OpenCode (`opencode service start`, puerto
  4096). Conéctate desde la app con `opencode pair` (enlace de un solo uso, 5
  min) o con la URL + contraseña en `~/.config/opencode/service.json`.
- `AGENTS.md` documenta reglas solo-Termux para agentes (sudo opcional,
  política de red fail-closed, lista de lo que no tocar). En Termux el
  instalador mantiene además una copia gestionada en
  `~/.config/opencode/AGENTS.md`.
- El plugin de reintento llama a `scripts/recycle.sh` ante errores de límite
  gratuito, espera `warp=on` con una IP nueva y le pide a OpenCode reintentar.
- Un guard en segundo plano vigila el log de OpenCode por errores de límite y
  rota la salida aunque el plugin no esté activo.
- Todo es local: el proxy escucha en `127.0.0.1`, sin root y sin TUN.

## Notas de ARM de 32 bits

- `armv8l` (userland de 32 bits sobre kernel de 64) se trata como armv7.
- El backend WARP de 32 bits es la build estática `usque` linux_armv7 (sin
  loader dinámico).
- Android no tiene `/etc/resolv.conf`; ambos backends corren bajo `proot` con
  binds de `resolv.conf`/`hosts` (`pkg install proot`).
- La TUI de OpenCode necesita Node.js >= 26.4 (`pkg install nodejs`). En armv7
  el instalador refresca `pkg` y actualiza/reemplaza Node por la build con FFI;
  con Node más viejo sigue funcionando `opencode serve`.

## Solución de problemas

- `otc-doctor` muestra plataforma, binario, daemon, salud del túnel, IP de
  salida, guard y plugin.
- Túnel caído: `otc-start`; revisa `pkg install proot ca-certificates` y que la
  salida UDP 443 esté permitida.
- Desactivar el túnel: `touch ~/.local/share/opentermuxcode/.no-warp` (OpenCode
  falla cerrado; no hay modo directo). Bórralo y ejecuta `otc-start`.
- Logs: menú → Logs, `~/.local/share/opentermuxcode/logs/` y
  `~/.local/share/opencode/log/opencode.log`.

## Licencia

MIT — ver [LICENSE](LICENSE). Avisos de terceros en [NOTICE.md](NOTICE.md).
