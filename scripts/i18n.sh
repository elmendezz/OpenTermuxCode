#!/usr/bin/env bash
# OpenTermuxCode i18n — English / Español
# Sourced by every script. Language resolution: OTC_LANG env > $DEST/lang > LANG/LC_ALL > en.
# Usage: t KEY [printf args...]

otc_dest_dir() { printf '%s\n' "${OUC_WARP_DEST:-$HOME/.local/share/opentermuxcode}"; }

otc_lang_detect() {
  local l
  if [ -n "${OTC_LANG:-}" ]; then printf '%s\n' "$OTC_LANG"; return 0; fi
  l="$(otc_dest_dir)/lang"
  if [ -s "$l" ]; then tr -d '[:space:]' < "$l"; return 0; fi
  case "${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}" in
    es*|*.es|*_ES*) printf 'es\n' ;;
    *) printf 'en\n' ;;
  esac
}

OTC_LANG="$(otc_lang_detect)"
case "${OTC_LANG:-}" in
  es|en) ;;
  *) OTC_LANG=en ;;
esac
export OTC_LANG

otc_save_lang() {
  local d
  d="$(otc_dest_dir)"
  mkdir -p "$d" 2>/dev/null || true
  printf '%s\n' "$1" > "$d/lang" 2>/dev/null || true
  OTC_LANG="$1"
  export OTC_LANG
}

t() {
  local key="$1"; shift
  local fmt
  if [ "$OTC_LANG" = es ]; then
    fmt="${OTC_ES[$key]:-}"
  else
    fmt="${OTC_EN[$key]:-}"
  fi
  [ -n "$fmt" ] || fmt="$key"
  # shellcheck disable=SC2059
  printf "$fmt" "$@"
  printf '\n'
}

otc_lang_switch() {
  case "$1" in
    es|en)
      otc_save_lang "$1"
      if [ "$1" = es ]; then t lg_set "español"; else t lg_set "English"; fi
      ;;
    *) t lg_usage ;;
  esac
}

declare -A OTC_ES OTC_EN

OTC_EN=(
  # --- generic -------------------------------------------------------------
  [not_supported]='Platform not supported for the WARP tunnel: %s/%s (backend %s).'
  [using_direct]='WARP tunnel unavailable; opencode will run in direct mode.'
  [lg_usage]='Usage: otc-lang [es|en]'
  [lg_set]='Language switched to %s.'
  [lg_note]='Reopen the menu (otc) to see the change.'

  # --- install.sh ----------------------------------------------------------
  [lang_prompt]='Choose language / Elige el idioma:  [1] Español  [2] English'
  [lang_invalid]='Invalid option; using %s.'
  [banner_tag]='OpenCode for Termux · 32 & 64-bit ARM · rootless WARP tunnel'
  [step1]='1/6 Environment'
  [step2]='2/6 Runtime files'
  [step3]='3/6 OpenCode'
  [step4]='4/6 WARP tunnel'
  [step5]='5/6 Launchers & PATH'
  [step6]='6/6 Retry plugin'
  [plat_info]='Platform: %s/%s · backend: %s · dest: %s'
  [pkg_install]='Installing Termux dependencies (%s)...'
  [pkg_failed]='Could not install all Termux dependencies; continuing with what is available.'
  [pkg_repair]='Termux package state is broken; repairing with pkg upgrade / apt --fix-broken...'
  [pkg_node_replace]='Replacing nodejs-lts with nodejs (FFI build)...'
  [no_curl]='curl is missing. Install it with: pkg install curl'
  [no_curl_non]='curl is missing; install it with your system package manager.'
  [backend_bad]='Unknown backend: %s (use: usque or minimal)'
  [backend_auto]='Backend %s is not supported on %s/%s; using %s.'
  [backend_none]='No %s binary for %s/%s. Try: --backend usque'
  [backend_note]='Backend %s selected.'
  [copy_files]='Copying scripts to %s'
  [binary_dl]='Fetching %s (%s)...'
  [binary_ok]='Binary ready: %s (%s)'
  [binary_fail]='Could not fetch the %s binary (%s).'
  [binerr1]='download/network error'
  [binerr2]='unsupported platform'
  [binerr3]='checksum mismatch'
  [binerr4]='extract failed'
  [binerr5]='binary missing in archive'
  [binary_direct]='Tunnel disabled for now (.no-warp); opencode will run direct. Retry later with: otc-start'
  [config_written]='warp-minimal config written: %s'
  [opencode_found]='OpenCode found: %s (%s)'
  [opencode_missing]='No real opencode found; the tunnel was installed anyway. Run: bash %s/scripts/install-opencode.sh'
  [tunnel_stopping]='Stopping previous tunnel...'
  [tunnel_start]='Starting WARP tunnel...'
  [tunnel_ok]='WARP tunnel is up (backend %s).'
  [tunnel_fail]='Tunnel did not start; opencode will run direct and self-heal on use.'
  [launcher_backup]='Backed up previous opencode to %s'
  [launcher_ok]='Launchers installed in %s'
  [path_ok]='PATH updated in ~/.bashrc and ~/.profile'
  [plugin_installed]='Plugin copied to %s'
  [plugin_configured]='Plugin registered in %s'
  [plugin_config_missing]='python3 missing; register the plugin manually in %s'
  [plugin_config_fail]='Could not edit %s; add the plugin manually.'
  [ready_title]='OpenTermuxCode installed'
  [ready_run]='Type: opencode   (or: otc for the menu)'
  [ready_reload]='Reload your shell: source ~/.bashrc'
  [ready_lang]='Language: %s (change with: otc-lang es|en)'
  [help_usage]='Usage: install.sh [--lang es|en] [--backend usque|minimal] [--no-opencode] [--no-tunnel]'

  # --- install-opencode.sh -------------------------------------------------
  [oc_start]='Installing OpenCode for %s (%s)...'
  [oc_not_termux]='Outside Termux OpenCode is not installed automatically. Install it from https://opencode.ai/docs/install and re-run.'
  [oc_arch]='Unknown Termux architecture: %s'
  [oc_already]='OpenCode already installed: %s (%s)'
  [oc_arm64]='Fetching OpenCode %s (aarch64, native)...'
  [oc_arm32]='Fetching OpenCode %s (armv7, native)...'
  [oc_dl_fail]='Could not download OpenCode; trying pkg/npm fallback...'
  [oc_sha_fail]='SHA-256 mismatch for %s; install aborted.'
  [oc_inst_fail]='Installation of package %s failed.'
  [oc_installed]='OpenCode installed: %s'
  [oc_node_old]='Termux Node lacks --experimental-ffi (needs >= 26.4). TUI may fail; "opencode serve" still works. Try: pkg install nodejs'
  [oc_tui_ready]='Node with --experimental-ffi: TUI ready.'
  [oc_deps]='Installing dependencies (ca-certificates, curl, ripgrep, nodejs)...'
  [oc_node_upgrade]='Upgrading Node.js to a version with --experimental-ffi (Node.js >= 26.4)...'
  [oc_fix_deps]='Resolving package dependencies with apt...'
  [oc_fallback_pkg]='Trying: pkg install -y opencode'
  [oc_fallback_npm]='Trying: npm install -g opencode-ai'
  [oc_verify_fail]='Could not verify "opencode --version".'
  [oc_archive_fix]='Web UI assets missing (empty app-archive.bin); downloading them...'
  [oc_archive_ok]='OpenCode web UI assets restored.'
  [oc_archive_fail]='Could not restore app-archive.bin; the web UI may keep returning 500.'

  # --- warp-start.sh -------------------------------------------------------
  [ws_disabled]='Tunnel disabled (.no-warp). Re-run the installer or delete %s.'
  [ws_already]='Tunnel already running (backend %s).'
  [ws_stop_old]='Stopping previous daemon...'
  [ws_port_busy]='Port %s is still busy; could not start %s.'
  [ws_no_proot]='proot is missing (needed on Android for DNS). Install it: pkg install proot'
  [ws_bin_missing]='Binary %s is missing or not executable. Reinstall with install.sh.'
  [ws_register]='Registering WARP device (usque)...'
  [ws_register_fail]='usque registration failed. Check connectivity (UDP 443) and retry.'
  [ws_starting]='Starting %s on 127.0.0.1:%s...'
  [ws_fail]='Tunnel did not become healthy in time.'
  [ws_logs]='Last lines of %s:'
  [ws_ok]='Tunnel ready: %s (%s) · proxy http://127.0.0.1:%s'
  [ws_hint_android]='Hints: pkg install proot ca-certificates; make sure UDP 443 is allowed out.'

  # --- warp-stop.sh --------------------------------------------------------
  [wst_stop]='Stopping tunnel...'
  [wst_ok]='Tunnel stopped.'

  # --- warp-hop.sh ---------------------------------------------------------
  [wh_rotating]='Rotating WARP exit...'
  [wh_recycle_fail]='Could not recycle the backend.'
  [wh_before]='Current IP: %s'
  [wh_ok]='New WARP exit: %s -> %s'
  [wh_nochange]='Exit IP did not change (%s); try again.'
  [wh_down]='Tunnel did not become healthy again.'

  # --- warp-guard.sh -------------------------------------------------------
  [gd_hit]='free limit found in log -> rotating WARP exit'
  [gd_fail]='backend recycle failed'
  [gd_cooldown]='cooling down (%ss); skipping'
  [gd_env_fix]='OpenCode server lacks the tunnel proxy env -> restarting through the shim'
  [gd_env_ok]='OpenCode server restarted with the tunnel proxy env'
  [gd_env_fail]='could not restart OpenCode server with the tunnel proxy env; retrying later'

  # --- lane.sh -------------------------------------------------------------
  [ln_missing]='Real OpenCode binary not found (shims are ignored).'
  [ln_missing_hint]='Install it with: bash %s/scripts/install-opencode.sh  (or check: otc-doctor)'
  [ln_direct_nowarp]='Tunnel disabled (.no-warp): opencode runs direct.'
  [ln_down]='Tunnel down: opencode runs direct while healing in background (otc-start to retry).'

  # --- warp-doctor.sh ------------------------------------------------------
  [doc_title]='OpenTermuxCode · Doctor'
  [doc_platform]='Platform: %s/%s · backend: %s'
  [doc_proot]='proot: %s'
  [doc_nowarp]='.no-warp flag: %s'
  [doc_bin]='Binary %s: %s (%s)'
  [doc_opencode]='Real OpenCode: %s'
  [doc_shim]='Shim ~/.local/bin/opencode: %s'
  [doc_path]='PATH in ~/.bashrc/.profile: %s'
  [doc_daemon]='Daemon %s: %s (pid %s)'
  [doc_health]='Tunnel health (warp=on): %s'
  [doc_egress]='Egress: ip=%s warp=%s'
  [doc_guard]='Guard: %s'
  [doc_plugin]='Retry plugin: %s'
  [doc_summary]='Result: %s ok, %s failures'
  [doc_tips]='Tips: otc-hop (rotate IP) · otc-start (restart tunnel) · otc (menu)'
  [doc_ok]='ok'
  [doc_fail]='FAIL'
  [doc_present]='present'
  [doc_absent]='absent'

  # --- warp-upgrade.sh -----------------------------------------------------
  [up_current]='Installed version: %s · latest release: %s'
  [up_latest_fail]='Could not query the latest release (network?).'
  [up_uptodate]='Backend is already up to date (%s).'
  [up_downloading]='Downloading %s...'
  [up_fail]='Could not download the new binary (%s).'
  [up_ok]='Backend updated: %s -> %s'
  [up_rollback]='New version failed to start; restored %s.'

  # --- uninstall.sh --------------------------------------------------------
  [un_title]='Uninstalling OpenTermuxCode...'
  [boot_installed]='Termux:Boot script ready: %s'
  [boot_guide]='Auto-start at boot needs the Termux:Boot app: install it from F-Droid and open it once.'
  [boot_fail]='Could not create the Termux:Boot script at %s'
  [boot_removed]='Termux:Boot script removed.'
  [doc_boot]='Termux:Boot script: %s'
  [un_done]='OpenTermuxCode uninstalled. OpenCode and ~/.config/opencode are kept.'
  [un_nothing]='Nothing installed at %s.'
  [un_plugin]='Retry plugin removed from config.'

  # --- menu.sh -------------------------------------------------------------
  [m_sub]='OpenCode + WARP for Termux · ARM 32/64-bit · no root'
  [m_item1]='Open opencode'
  [m_hint1]='TUI behind the tunnel'
  [m_item2]='Status / Unlimited status'
  [m_hint2]='tunnel, IP, plugin, versions'
  [m_item3]='Restart WARP tunnel'
  [m_hint3]='daemon + guard'
  [m_item4]='Rotate WARP IP (/64)'
  [m_hint4]='fresh egress identity'
  [m_item5]='Doctor'
  [m_hint5]='full diagnostics'
  [m_item6]='Logs'
  [m_hint6]='opencode · tunnel · guard · plugin'
  [m_item7]='Language / Idioma'
  [m_hint7]='English / español'
  [m_item8]='About & updates'
  [m_hint8]='credits · update backend'
  [m_item9]='Uninstall'
  [m_hint9]='remove runtime, launchers & plugin'
  [m_item0]='Exit'
  [m_prompt]='Choice'
  [m_bye]='Bye.'
  [m_continue]='Press Enter to go back...'
  [m_running]='Running opencode...'
  [m_status_title]='Tunnel status'
  [m_st_backend]='Backend: %s (%s)'
  [m_st_binver]='Binary version: %s'
  [m_st_daemon]='Daemon: %s'
  [m_st_guard]='Guard: %s'
  [m_st_egress]='Egress: %s'
  [m_st_opencode]='OpenCode: %s'
  [m_st_plugin]='Retry plugin: %s'
  [m_st_plugin_on]='installed & configured'
  [m_st_plugin_off]='not configured'
  [st_on]='running'
  [st_off]='stopped'
  [st_yes]='yes'
  [st_no]='no'
  [st_ok]='ok'
  [st_fail]='fail'
  [st_missing]='missing'
  [m_unlimited]='How the unlimited lane works:
  · A free-model limit (quota / 429 / 5xx) triggers a WARP exit rotation (/64).
  · The retry plugin waits for warp=on with a new IP, then asks opencode to
    retry the request automatically.
  · The background guard watches opencode.log for free-limit errors and
    rotates the exit even without the plugin.
  · Everything is local: the proxy listens on 127.0.0.1 only. No root.'
  [m_logs_title]='Logs'
  [m_logs_prompt]='Log number (0 = back)'
  [m_logs_missing]='No log yet at %s'
  [m_about]='OpenTermuxCode - OpenCode + WARP lane for Termux (32 & 64-bit ARM).

  · Local WARP proxy: 127.0.0.1:8789
  · Menu: otc · Doctor: otc-doctor · Rotate IP: otc-hop
  · Update backend: option 1 below'
  [m_update_ask]='Check backend update (%s)? [y/N]'
  [m_lang_title]='Current language: %s'
  [m_lang_prompt]='[1] Español  [2] English  [0] Back'
  [m_uninstall_confirm]='Uninstall OpenTermuxCode? OpenCode and your config are kept. [y/N]'
  [m_uninstall_cancel]='Cancelled.'
)

OTC_ES=(
  # --- generic -------------------------------------------------------------
  [not_supported]='Plataforma no soportada para el túnel WARP: %s/%s (backend %s).'
  [using_direct]='Túnel WARP no disponible; opencode se ejecutará en modo directo.'
  [lg_usage]='Uso: otc-lang [es|en]'
  [lg_set]='Idioma cambiado a %s.'
  [lg_note]='Reabre el menú (otc) para ver el cambio.'

  # --- install.sh ----------------------------------------------------------
  [lang_prompt]='Elige el idioma / Choose language:  [1] Español  [2] English'
  [lang_invalid]='Opción no válida; usando %s.'
  [banner_tag]='OpenCode para Termux · ARM de 32 y 64 bits · túnel WARP sin root'
  [step1]='1/6 Entorno'
  [step2]='2/6 Archivos de runtime'
  [step3]='3/6 OpenCode'
  [step4]='4/6 Túnel WARP'
  [step5]='5/6 Lanzadores y PATH'
  [step6]='6/6 Plugin de reintento'
  [plat_info]='Plataforma: %s/%s · backend: %s · destino: %s'
  [pkg_install]='Instalando dependencias de Termux (%s)...'
  [pkg_failed]='No se pudieron instalar todas las dependencias de Termux; continúo con lo que haya.'
  [pkg_repair]='El estado de paquetes de Termux está roto; reparando con pkg upgrade / apt --fix-broken...'
  [pkg_node_replace]='Reemplazando nodejs-lts por nodejs (build con FFI)...'
  [no_curl]='Falta curl. Instálalo con: pkg install curl'
  [no_curl_non]='Falta curl; instálalo con el gestor de paquetes del sistema.'
  [backend_bad]='Backend desconocido: %s (usa: usque o minimal)'
  [backend_auto]='El backend %s no está soportado en %s/%s; usando %s.'
  [backend_none]='No hay binario de %s para %s/%s. Prueba: --backend usque'
  [backend_note]='Backend seleccionado: %s.'
  [copy_files]='Copiando scripts a %s'
  [binary_dl]='Obteniendo %s (%s)...'
  [binary_ok]='Binario listo: %s (%s)'
  [binary_fail]='No se pudo obtener el binario %s (%s).'
  [binerr1]='error de descarga/red'
  [binerr2]='plataforma no soportada'
  [binerr3]='checksum inválido'
  [binerr4]='no se pudo extraer el archivo'
  [binerr5]='binario no encontrado en el archivo'
  [binary_direct]='Túnel desactivado por ahora (.no-warp); opencode correrá directo. Reintenta luego con: otc-start'
  [config_written]='Configuración de warp-minimal escrita: %s'
  [opencode_found]='OpenCode detectado: %s (%s)'
  [opencode_missing]='No se encontró opencode real; el túnel se instaló igual. Ejecuta: bash %s/scripts/install-opencode.sh'
  [tunnel_stopping]='Deteniendo túnel anterior...'
  [tunnel_start]='Iniciando túnel WARP...'
  [tunnel_ok]='Túnel WARP activo (backend %s).'
  [tunnel_fail]='El túnel no arrancó; opencode correrá directo y se auto-reparará al usarse.'
  [launcher_backup]='Respaldo del opencode previo en %s'
  [launcher_ok]='Lanzadores instalados en %s'
  [path_ok]='PATH actualizado en ~/.bashrc y ~/.profile'
  [plugin_installed]='Plugin copiado en %s'
  [plugin_configured]='Plugin registrado en %s'
  [plugin_config_missing]='Falta python3; registra el plugin a mano en %s'
  [plugin_config_fail]='No se pudo editar %s; agrega el plugin a mano.'
  [ready_title]='OpenTermuxCode instalado'
  [ready_run]='Escribe: opencode   (o: otc para el menú)'
  [ready_reload]='Recarga tu shell: source ~/.bashrc'
  [ready_lang]='Idioma: %s (cámbialo con: otc-lang es|en)'
  [help_usage]='Uso: install.sh [--lang es|en] [--backend usque|minimal] [--no-opencode] [--no-tunnel]'

  # --- install-opencode.sh -------------------------------------------------
  [oc_start]='Instalando OpenCode para %s (%s)...'
  [oc_not_termux]='Fuera de Termux no se instala OpenCode automáticamente. Instálalo desde https://opencode.ai/docs/install y vuelve a ejecutar.'
  [oc_arch]='Arquitectura Termux no reconocida: %s'
  [oc_already]='OpenCode ya está instalado: %s (%s)'
  [oc_arm64]='Obteniendo OpenCode %s (aarch64, nativo)...'
  [oc_arm32]='Obteniendo OpenCode %s (armv7, nativo)...'
  [oc_dl_fail]='No se pudo descargar OpenCode; probando respaldo con pkg/npm...'
  [oc_sha_fail]='SHA-256 no coincide para %s; instalación abortada.'
  [oc_inst_fail]='Falló la instalación del paquete %s.'
  [oc_installed]='OpenCode instalado: %s'
  [oc_node_old]='El Node de Termux no soporta --experimental-ffi (necesita >= 26.4). La TUI puede fallar; "opencode serve" sí funciona. Prueba: pkg install nodejs'
  [oc_tui_ready]='Node con --experimental-ffi: TUI lista.'
  [oc_deps]='Instalando dependencias (ca-certificates, curl, ripgrep, nodejs)...'
  [oc_node_upgrade]='Actualizando Node.js a una versión con --experimental-ffi (Node.js >= 26.4)...'
  [oc_fix_deps]='Resolviendo dependencias del paquete con apt...'
  [oc_fallback_pkg]='Intentando: pkg install -y opencode'
  [oc_fallback_npm]='Intentando: npm install -g opencode-ai'
  [oc_verify_fail]='No se pudo verificar "opencode --version".'
  [oc_archive_fix]='Faltan los recursos web (app-archive.bin vacío); descargándolos...'
  [oc_archive_ok]='Recursos web de OpenCode restaurados.'
  [oc_archive_fail]='No se pudo restaurar app-archive.bin; la web podría seguir devolviendo 500.'

  # --- warp-start.sh -------------------------------------------------------
  [ws_disabled]='Túnel desactivado (.no-warp). Vuelve a ejecutar el instalador o borra %s.'
  [ws_already]='El túnel ya está activo (backend %s).'
  [ws_stop_old]='Deteniendo daemon anterior...'
  [ws_port_busy]='El puerto %s sigue ocupado; no se pudo iniciar %s.'
  [ws_no_proot]='Falta proot (necesario en Android para DNS). Instálalo: pkg install proot'
  [ws_bin_missing]='No existe el binario %s o no es ejecutable. Reinstala con install.sh.'
  [ws_register]='Registrando dispositivo WARP (usque)...'
  [ws_register_fail]='Falló el registro de usque. Revisa la conexión (UDP 443) y reintenta.'
  [ws_starting]='Iniciando %s en 127.0.0.1:%s...'
  [ws_fail]='El túnel no respondió a tiempo.'
  [ws_logs]='Últimas líneas de %s:'
  [ws_ok]='Túnel listo: %s (%s) · proxy http://127.0.0.1:%s'
  [ws_hint_android]='Pistas: pkg install proot ca-certificates; revisa que UDP 443 tenga salida a internet.'

  # --- warp-stop.sh --------------------------------------------------------
  [wst_stop]='Deteniendo túnel...'
  [wst_ok]='Túnel detenido.'

  # --- warp-hop.sh ---------------------------------------------------------
  [wh_rotating]='Rotando salida WARP...'
  [wh_recycle_fail]='No se pudo reciclar el backend.'
  [wh_before]='IP actual: %s'
  [wh_ok]='Nueva salida WARP: %s -> %s'
  [wh_nochange]='La IP de salida no cambió (%s); prueba otra vez.'
  [wh_down]='El túnel no volvió a estar sano.'

  # --- warp-guard.sh -------------------------------------------------------
  [gd_hit]='límite gratuito detectado en el log -> rotando salida WARP'
  [gd_fail]='falló el reciclado del backend'
  [gd_cooldown]='en enfriamiento (%ss); omitiendo'
  [gd_env_fix]='el servidor OpenCode no tiene el proxy del túnel en su entorno -> reiniciando por el shim'
  [gd_env_ok]='servidor OpenCode reiniciado con el proxy del túnel en su entorno'
  [gd_env_fail]='no se pudo reiniciar el servidor OpenCode con el proxy del túnel; se reintentará luego'

  # --- lane.sh -------------------------------------------------------------
  [ln_missing]='No se encontró el binario real de OpenCode (se ignoran los shims).'
  [ln_missing_hint]='Instálalo con: bash %s/scripts/install-opencode.sh  (o revisa: otc-doctor)'
  [ln_direct_nowarp]='Túnel desactivado (.no-warp): opencode corre directo.'
  [ln_down]='Túnel caído: opencode corre directo mientras se repara en segundo plano (otc-start para reintentar).'

  # --- warp-doctor.sh ------------------------------------------------------
  [doc_title]='OpenTermuxCode · Doctor'
  [doc_platform]='Plataforma: %s/%s · backend: %s'
  [doc_proot]='proot: %s'
  [doc_nowarp]='Archivo .no-warp: %s'
  [doc_bin]='Binario %s: %s (%s)'
  [doc_opencode]='OpenCode real: %s'
  [doc_shim]='Shim ~/.local/bin/opencode: %s'
  [doc_path]='PATH en ~/.bashrc/.profile: %s'
  [doc_daemon]='Daemon %s: %s (pid %s)'
  [doc_health]='Salud del túnel (warp=on): %s'
  [doc_egress]='Salida: ip=%s warp=%s'
  [doc_guard]='Guard: %s'
  [doc_plugin]='Plugin retry: %s'
  [doc_summary]='Resultado: %s ok, %s fallos'
  [doc_tips]='Consejos: otc-hop (rotar IP) · otc-start (reiniciar túnel) · otc (menú)'
  [doc_ok]='ok'
  [doc_fail]='FALLA'
  [doc_present]='presente'
  [doc_absent]='ausente'

  # --- warp-upgrade.sh -----------------------------------------------------
  [up_current]='Versión instalada: %s · última release: %s'
  [up_latest_fail]='No se pudo consultar la última release (¿red?).'
  [up_uptodate]='El backend ya está en la última versión (%s).'
  [up_downloading]='Descargando %s...'
  [up_fail]='No se pudo descargar el binario nuevo (%s).'
  [up_ok]='Backend actualizado: %s -> %s'
  [up_rollback]='La nueva versión no arrancó; se restauró %s.'

  # --- uninstall.sh --------------------------------------------------------
  [un_title]='Desinstalando OpenTermuxCode...'
  [boot_installed]='Script de Termux:Boot listo: %s'
  [boot_guide]='El auto-arranque al encender requiere la app Termux:Boot: instálala desde F-Droid y ábrela una vez.'
  [boot_fail]='No se pudo crear el script de Termux:Boot en %s'
  [boot_removed]='Script de Termux:Boot eliminado.'
  [doc_boot]='Script de Termux:Boot: %s'
  [un_done]='OpenTermuxCode desinstalado. OpenCode y ~/.config/opencode se conservan.'
  [un_nothing]='No había nada instalado en %s.'
  [un_plugin]='Plugin retry quitado de la config.'

  # --- menu.sh -------------------------------------------------------------
  [m_sub]='OpenCode + WARP para Termux · ARM 32/64 bits · sin root'
  [m_item1]='Abrir opencode'
  [m_hint1]='TUI con el túnel activo'
  [m_item2]='Estado / Unlimited status'
  [m_hint2]='túnel, IP, plugin, versiones'
  [m_item3]='Reiniciar túnel WARP'
  [m_hint3]='daemon + guard'
  [m_item4]='Rotar IP WARP (/64)'
  [m_hint4]='nueva identidad de salida'
  [m_item5]='Doctor'
  [m_hint5]='diagnóstico completo'
  [m_item6]='Logs'
  [m_hint6]='opencode · túnel · guard · plugin'
  [m_item7]='Idioma / Language'
  [m_hint7]='español / English'
  [m_item8]='Acerca de y actualizaciones'
  [m_hint8]='créditos · actualizar backend'
  [m_item9]='Desinstalar'
  [m_hint9]='quita runtime, lanzadores y plugin'
  [m_item0]='Salir'
  [m_prompt]='Opción'
  [m_bye]='Hasta luego.'
  [m_continue]='Enter para volver...'
  [m_running]='Ejecutando opencode...'
  [m_status_title]='Estado del túnel'
  [m_st_backend]='Backend: %s (%s)'
  [m_st_binver]='Versión del binario: %s'
  [m_st_daemon]='Daemon: %s'
  [m_st_guard]='Guard: %s'
  [m_st_egress]='Salida: %s'
  [m_st_opencode]='OpenCode: %s'
  [m_st_plugin]='Plugin retry: %s'
  [m_st_plugin_on]='instalado y configurado'
  [m_st_plugin_off]='sin configurar'
  [st_on]='activo'
  [st_off]='detenido'
  [st_yes]='sí'
  [st_no]='no'
  [st_ok]='ok'
  [st_fail]='falla'
  [st_missing]='faltante'
  [m_unlimited]='Cómo funciona el carril unlimited:
  · Un límite de modelo gratuito (cuota / 429 / 5xx) dispara una rotación
    de salida WARP (/64).
  · El plugin de reintento espera warp=on con una IP nueva y le pide a
    opencode que reintente la petición automáticamente.
  · El guard en segundo plano vigila opencode.log por errores de límite
    gratuito y rota la salida aunque el plugin no esté activo.
  · Todo es local: el proxy escucha solo en 127.0.0.1. Sin root.'
  [m_logs_title]='Logs'
  [m_logs_prompt]='Número de log (0 = volver)'
  [m_logs_missing]='Aún no hay log en %s'
  [m_about]='OpenTermuxCode - OpenCode + carril WARP para Termux (ARM 32 y 64 bits).

  · Proxy WARP local: 127.0.0.1:8789
  · Menú: otc · Doctor: otc-doctor · Rotar IP: otc-hop
  · Actualizar backend: opción 1 abajo'
  [m_update_ask]='¿Buscar actualización del backend (%s)? [s/N]'
  [m_lang_title]='Idioma actual: %s'
  [m_lang_prompt]='[1] Español  [2] English  [0] Volver'
  [m_uninstall_confirm]='¿Desinstalar OpenTermuxCode? OpenCode y tu config se conservan. [s/N]'
  [m_uninstall_cancel]='Cancelado.'
)
