#!/system/bin/sh
# X1 Kernel Manager - app optimisation (speed-profile dexopt)
# v2.14.0
#
# Sourced by ox/common.sh. Re-compiles installed apps with ART's speed-profile
# filter: the parts of each app you actually use are compiled ahead of time from
# its usage profile, the rest stays interpreted/JIT. It is the same filter
# Android's own idle-maintenance job uses, so it never makes apps larger than
# stock would.
#
# Why a button: after an OTA or a fresh ROM install, apps start in "verify" mode
# and Android only re-optimises them during idle maintenance (charging + screen
# off), which can take days. Running it once makes the phone feel normal
# straight away. A kernel change does NOT invalidate compiled app code, so after
# a kernel flash it is optional.
#
# Runs as a detached background worker; the WebUI polls dexopt-status. It pauses
# when the battery is hot and stops on low battery (not charging).

DEX_STATE="$STATE_DIR/dexopt.state"
DEX_LOG="$STATE_DIR/dexopt.log"
DEX_PID="$STATE_DIR/dexopt.pid"
DEX_SEEN="$STATE_DIR/dexopt.seen"
DEX_LAST="$STATE_DIR/dexopt.last"
DEX_SUGGEST="$STATE_DIR/dexopt.suggest"

dex_os_id()     { getprop ro.build.fingerprint 2>/dev/null; }
dex_kernel_id() { echo "$(uname -r 2>/dev/null) $(uname -v 2>/dev/null)"; }

dex_kv() { sed -n "s/^$1=//p" "$2" 2>/dev/null | head -1; }

dex_running() {
  [ -s "$DEX_PID" ] || return 1
  _p="$(cat "$DEX_PID" 2>/dev/null)"
  [ -n "$_p" ] && [ -d "/proc/$_p" ] && grep -q "dexopt-run" "/proc/$_p/cmdline" 2>/dev/null
}

# Write the whole state file at once (small; atomic rename).
dex_state() {
  # $1 state, then optional total done ok failed current
  {
    echo "state=$1"
    echo "total=${2:-0}"
    echo "done=${3:-0}"
    echo "ok=${4:-0}"
    echo "failed=${5:-0}"
    echo "current=${6:-}"
    echo "started=${DEX_STARTED:-}"
    echo "updated=$(date +%s)"
  } > "$DEX_STATE.tmp" 2>/dev/null && mv -f "$DEX_STATE.tmp" "$DEX_STATE" 2>/dev/null
}

# ---- change detection (boot-completed) --------------------------------------
# Compares this boot's OS fingerprint and kernel with the previous boot and
# leaves a suggestion for the WebUI. Cheap: two getprops and a file read.
dexopt_boot_check() {
  os="$(dex_os_id)"; kr="$(dex_kernel_id)"
  prev_os="$(dex_kv os "$DEX_SEEN")"; prev_kr="$(dex_kv kernel "$DEX_SEEN")"
  reason=""
  if [ ! -f "$DEX_SEEN" ] && [ ! -f "$DEX_LAST" ]; then
    reason="first"
  elif [ -n "$prev_os" ] && [ "$prev_os" != "$os" ]; then
    reason="os"
  elif [ -n "$prev_kr" ] && [ "$prev_kr" != "$kr" ]; then
    reason="kernel"
  fi
  printf 'os=%s\nkernel=%s\n' "$os" "$kr" > "$DEX_SEEN" 2>/dev/null
  if [ -n "$reason" ]; then
    # an OS change outranks a pending kernel/first suggestion
    cur="$(cat "$DEX_SUGGEST" 2>/dev/null)"
    case "$cur" in os) ;; *) echo "$reason" > "$DEX_SUGGEST" 2>/dev/null ;; esac
    log "DEXOPT: suggestion '$reason' (os ${prev_os:-none} -> $os)"
  fi
  # Optional unattended run, only after an OS change (where it matters).
  case "$(cfg_get dexopt_auto 0)" in
    1|true|on)
      if [ "$(cat "$DEX_SUGGEST" 2>/dev/null)" = "os" ] && ! dex_running; then
        log "DEXOPT: auto-run scheduled (OS changed)"
        dexopt_start auto >/dev/null 2>&1
      fi ;;
  esac
  return 0
}

# ---- worker ------------------------------------------------------------------
dex_batt_ok() {
  cap="$(batt_read capacity | tr -d '\r')"; st="$(batt_status)"
  case "$st" in Charging|Full) return 0 ;; esac
  [ -z "$cap" ] && return 0          # no battery node readable: do not block
  [ "$cap" -ge 15 ] 2>/dev/null
}

dex_cool_wait() {
  # wait (max ~5 min) while the battery is at or above 44 C
  _w=0
  while [ "$(batt_temp_c 2>/dev/null | cut -d. -f1)" -ge 44 ] 2>/dev/null && [ $_w -lt 15 ]; do
    [ $_w = 0 ] && echo "$(date '+%T') hot battery, pausing" >> "$DEX_LOG"
    sleep 20; _w=$((_w+1))
  done
}

dex_notify() {
  cmd notification post -S bigtext -t "X1 Kernel Manager" ox_dexopt "$1" >/dev/null 2>&1 || true
}

dexopt_run() {
  mode="${1:-manual}"
  echo $$ > "$DEX_PID"
  DEX_STARTED="$(date +%s)"
  : > "$DEX_LOG"
  echo "$(date '+%F %T') start ($mode) filter=speed-profile" >> "$DEX_LOG"
  if [ "$mode" = "auto" ]; then
    dex_state waiting 0 0 0 0 "starts 2 min after boot"
    sleep 120
  fi
  # wait until package manager answers (in case we were started early)
  _i=0; until cmd package list packages >/dev/null 2>&1 || [ $_i -ge 30 ]; do sleep 2; _i=$((_i+1)); done
  pkgs="$(cmd package list packages -e 2>/dev/null | sed 's/^package://' | sort)"
  total="$(printf '%s\n' "$pkgs" | grep -c .)"
  [ "$total" -gt 0 ] 2>/dev/null || { dex_state failed 0 0 0 0 "package list unavailable"; rm -f "$DEX_PID"; return 1; }
  n=0; ok=0; bad=0
  dex_state running "$total" 0 0 0 ""
  for p in $pkgs; do
    if [ -f "$STATE_DIR/dexopt.cancel" ]; then
      rm -f "$STATE_DIR/dexopt.cancel"
      dex_state cancelled "$total" "$n" "$ok" "$bad" ""
      echo "$(date '+%F %T') cancelled at $n/$total" >> "$DEX_LOG"
      rm -f "$DEX_PID"; return 0
    fi
    if [ $((n % 10)) = 0 ]; then
      if ! dex_batt_ok; then
        dex_state "stopped: low battery" "$total" "$n" "$ok" "$bad" ""
        echo "$(date '+%F %T') stopped: battery below 15% and not charging" >> "$DEX_LOG"
        dex_notify "App optimisation paused at $n/$total: battery low. Run it again while charging."
        rm -f "$DEX_PID"; return 0
      fi
      dex_cool_wait
    fi
    dex_state running "$total" "$n" "$ok" "$bad" "$p"
    out="$(cmd package compile -m speed-profile "$p" 2>&1)"
    case "$out" in
      *Success*) ok=$((ok+1)) ;;
      *) bad=$((bad+1)); echo "$p: $(echo "$out" | tr '\n' ' ' | cut -c1-160)" >> "$DEX_LOG" ;;
    esac
    n=$((n+1))
  done
  secs=$(( $(date +%s) - DEX_STARTED ))
  dex_state "done" "$total" "$n" "$ok" "$bad" ""
  printf 'date=%s\nos=%s\nkernel=%s\nok=%s\nfailed=%s\nsecs=%s\n' \
    "$(date '+%F %T')" "$(dex_os_id)" "$(dex_kernel_id)" "$ok" "$bad" "$secs" > "$DEX_LAST"
  rm -f "$DEX_SUGGEST"
  echo "$(date '+%F %T') done: $ok ok, $bad failed, ${secs}s" >> "$DEX_LOG"
  log "DEXOPT: done ok=$ok failed=$bad secs=$secs"
  dex_notify "App optimisation finished: $ok apps optimised in $((secs/60)) min."
  rm -f "$DEX_PID"
  return 0
}

# ---- user commands -------------------------------------------------------------
dexopt_start() {
  if dex_running; then echo "already running"; return 0; fi
  rm -f "$STATE_DIR/dexopt.cancel"
  _self="$MODDIR/ox/oxkm.sh"
  if have setsid; then
    setsid sh "$_self" dexopt-run "${1:-manual}" </dev/null >/dev/null 2>&1 &
  else
    nohup sh "$_self" dexopt-run "${1:-manual}" </dev/null >/dev/null 2>&1 &
  fi
  echo "started"
}

dexopt_cancel() {
  if dex_running; then
    : > "$STATE_DIR/dexopt.cancel"
    echo "stopping after the current app"
  else
    echo "not running"
  fi
}

dexopt_dismiss() { rm -f "$DEX_SUGGEST"; echo "suggestion dismissed"; }

# Machine-readable status for the WebUI (key=value), plus a few derived keys.
dexopt_status() {
  if [ -f "$DEX_STATE" ]; then
    cat "$DEX_STATE"
    st="$(dex_kv state "$DEX_STATE")"
    case "$st" in running|waiting) dex_running || echo "stale=1" ;; esac
  else
    echo "state=idle"
  fi
  echo "suggest=$(cat "$DEX_SUGGEST" 2>/dev/null)"
  if [ -f "$DEX_LAST" ]; then
    echo "last_date=$(dex_kv date "$DEX_LAST")"
    echo "last_ok=$(dex_kv ok "$DEX_LAST")"
    echo "last_failed=$(dex_kv failed "$DEX_LAST")"
    echo "last_secs=$(dex_kv secs "$DEX_LAST")"
  fi
  echo "auto=$(cfg_get dexopt_auto 0)"
}

dexopt_log() { tail -n "${1:-40}" "$DEX_LOG" 2>/dev/null || echo "(no log yet)"; }
