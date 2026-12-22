#!/system/bin/sh
# X1 Kernel Manager - SOTER key fixer engine
# v2.13.0, reworked in v2.18.1
#
# Integrates the "Soter Key Fixer" behaviour (original by 酷安@小黄泊) so you do
# not need a separate module. What it does, unchanged in mechanism: stop the
# SOTER daemon, clear the SOTER server app data so a stale/half-provisioned key
# is dropped, restart the daemon so it re-initialises. Repeated for 5 minutes
# after boot (every ~5s, ~60 passes) exactly like the original.
#
# The ONE improvement over the original: it does not hardcode "vendor.soter". It
# detects your device's real SOTER init service, so on a device where the daemon
# is named differently the fix actually targets it instead of silently doing
# nothing.
#
# HONEST SCOPE: this only unsticks a STALE key on an otherwise-valid device. It
# cannot make SOTER pass on a physically-unlocked bootloader -- the SOTER TA in
# the TEE reads the real verified-boot state, which no script or property spoof
# reaches. If *#899# fails every time, re-init will not change that; this is not
# a defect in the fix, it is the TEE root-of-trust wall (SOTER has no keybox/
# simulator equivalent the way Google attestation does).
#
# Sourced by ox/common.sh. Config keys:
#   soter_boot_fix   1  run the 5-min boot loop at every boot (default ON since
#                       v2.18.1, like the original module)
#   soter_service    "" cached detected service name (auto-detected if empty)

SOTER_APP="com.tencent.soter.soterserver"
SOTER_PID="$STATE_DIR/soter.pid"
SOTER_STATE="$STATE_DIR/soter.txt"

# ---- service detection ------------------------------------------------------
# v2.18.1: the original module's service, vendor.soter, is tried FIRST (it is
# what OnePlus/ColorOS use). The old code took the first init service with
# "soter" anywhere in its name, which could be the wrong one.
soter_detect_service() {
  ov="$(cfg_get soter_service "")"
  [ -n "$ov" ] && { echo "$ov"; return 0; }
  for cand in vendor.soter soter vendor.soterserver vendor.oplus.soter oplus.soter vendor.qti.soter; do
    [ -n "$(getprop "init.svc.$cand" 2>/dev/null)" ] && { echo "$cand"; return 0; }
  done
  svc="$(getprop 2>/dev/null | sed -n 's/^\[init\.svc\.\([^]]*soter[^]]*\)\].*/\1/p' | head -1)"
  [ -n "$svc" ] && { echo "$svc"; return 0; }
  echo ""; return 1
}
soter_service_name() { soter_detect_service; }

# ---- one fix pass -------------------------------------------------------------
# fast pass: the boot loop's timing (stop, 1 s, clear, start, 1 s), as original
soter_fix_once() {
  svc="$1"; [ -z "$svc" ] && return 1
  stop "$svc" 2>/dev/null
  sleep 1
  pm clear "$SOTER_APP" >/dev/null 2>&1
  start "$svc" 2>/dev/null
  sleep 1
  return 0
}
# full pass: the original Action button's timing (stop, 3 s, clear, start, 5 s)
soter_fix_full() {
  svc="$1"; [ -z "$svc" ] && return 1
  stop "$svc" 2>/dev/null
  sleep 3
  pm clear "$SOTER_APP" >/dev/null 2>&1
  start "$svc" 2>/dev/null
  sleep 5
  return 0
}

soter_running() {
  [ -s "$SOTER_PID" ] || return 1
  _p="$(cat "$SOTER_PID" 2>/dev/null)"
  [ -n "$_p" ] && [ -d "/proc/$_p" ] && grep -q "soter-run" "/proc/$_p/cmdline" 2>/dev/null
}

# ---- the 5-minute boot loop (worker) ------------------------------------------
# v2.18.1: runs as its own detached process (oxkm.sh soter-run) with a pid file,
# not a lock file. A lock left behind by a reboot mid-loop used to block the fix
# at every later boot.
soter_run() {
  echo $$ > "$SOTER_PID"
  n=0
  until [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] || [ "$n" -ge 120 ]; do
    sleep 5; n=$((n+1))
  done
  svc="$(soter_service_name)"
  if [ -z "$svc" ]; then
    printf 'last run: %s\nresult: no SOTER service found on this device\n' "$(date '+%F %T')" > "$SOTER_STATE"
    log "SOTER: no service detected, boot loop aborted"
    rm -f "$SOTER_PID"; return 0
  fi
  if ! pm path "$SOTER_APP" >/dev/null 2>&1; then
    printf 'last run: %s\nresult: SOTER app (%s) not installed\n' "$(date '+%F %T')" "$SOTER_APP" > "$SOTER_STATE"
    log "SOTER: app not installed, boot loop aborted"
    rm -f "$SOTER_PID"; return 0
  fi
  log "SOTER: boot loop start on '$svc'"
  printf 'running since: %s\nservice: %s\n' "$(date '+%F %T')" "$svc" > "$SOTER_STATE"
  end_ts=$(( $(date +%s) + 300 )); passes=0
  while [ "$(date +%s)" -lt "$end_ts" ]; do
    soter_fix_once "$svc"
    passes=$((passes+1))
    sleep 3
  done
  st="$(getprop "init.svc.$svc" 2>/dev/null)"
  printf 'last run: %s (boot loop)\nservice: %s (%s)\npasses: %s over 5 minutes\n' "$(date '+%F %T')" "$svc" "${st:-unknown}" "$passes" > "$SOTER_STATE"
  log "SOTER: boot loop done ($passes passes, $svc=$st)"
  rm -f "$SOTER_PID"
  return 0
}

# Called from service.sh: starts the worker right away (it waits for boot itself).
soter_boot_loop() {
  case "$(cfg_get soter_boot_fix 1)" in 1|true|True|on|On|yes|Yes) ;; *) return 0 ;; esac
  rm -f "$STATE_DIR/.soter_loop.lock" 2>/dev/null   # leftover from v2.13-v2.18.0
  soter_running && return 0
  if have setsid; then setsid sh "$MODDIR/ox/oxkm.sh" soter-run </dev/null >/dev/null 2>&1 &
  else nohup sh "$MODDIR/ox/oxkm.sh" soter-run </dev/null >/dev/null 2>&1 & fi
  return 0
}

# ---- on-demand run (WebUI button / Action) -----------------------------------
# v2.18.1: same timing as the original module's Action button, three times.
soter_fix_now() {
  svc="$(soter_service_name)"
  if [ -z "$svc" ]; then
    ui_row "SOTER service" "not found on this device" bad
    ui_note "If you know its name: oxkm.sh soter-set-service <name>" info
    return 0
  fi
  if soter_running; then
    ui_row "Boot loop" "still running; it is already re-initialising SOTER" warn
    return 0
  fi
  i=0
  while [ "$i" -lt 3 ]; do soter_fix_full "$svc"; i=$((i+1)); done
  st="$(getprop "init.svc.$svc" 2>/dev/null)"
  printf 'last run: %s (manual)\nservice: %s (%s)\npasses: 3 full\n' "$(date '+%F %T')" "$svc" "${st:-unknown}" > "$SOTER_STATE"
  log "SOTER: manual fix on '$svc', state=$st"
  ui_sec "SOTER fix" "3 full passes (stop, clear, restart)"
  ui_row "Service" "$svc (${st:-unknown})" "$(case "$st" in running) echo ok;; *) echo warn;; esac)"
  ui_note "Now dial *#899# and run the manual SOTER Key test. If it fails, run it once more." info
  return 0
}

# ---- status -------------------------------------------------------------------
soter_status() {
  svc="$(soter_service_name)"
  ui_sec "SOTER" "WeChat / Alipay fingerprint key service"
  ui_row "SOTER app" "$(pm path "$SOTER_APP" >/dev/null 2>&1 && echo present || echo "not installed")"
  if [ -n "$svc" ]; then
    st="$(getprop "init.svc.$svc" 2>/dev/null)"
    ui_row "Service" "$svc (${st:-unknown})" "$(case "$st" in running) echo ok;; *) echo warn;; esac)"
  else
    ui_row "Service" "not detected" warn
  fi
  if soter_running; then ui_row "Boot loop" "running now" ok
  else ui_row "Boot loop" "$(case "$(cfg_get soter_boot_fix 1)" in 1|true|on|yes) echo "on (every boot)";; *) echo off;; esac)"; fi
  ov="$(cfg_get soter_service "")"; [ -n "$ov" ] && ui_row "Service override" "$ov"
  if [ -f "$SOTER_STATE" ]; then
    while IFS= read -r l; do
      [ -n "$l" ] && ui_row "${l%%:*}" "${l#*: }"
    done < "$SOTER_STATE"
  fi
  [ -d /data/adb/modules/SoterFix ] && [ ! -f /data/adb/modules/SoterFix/disable ] && \
    ui_note "The separate Soter Key Fixer module is also enabled. Disable it: both would restart SOTER at the same time." warn
  ui_note "Fixes a SOTER key that gets stuck after unlocking the bootloader. Test with *#899# > manual SOTER Key test." info
  return 0
}
