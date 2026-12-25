#!/system/bin/sh
# X1 Kernel Manager - developer mode (v2.21.1)
#
# Off by default. While on, it keeps what the kernel log forgets: every kernel
# warning/crash message with its trace, plus a battery and sleep sample now and
# then. It only reads, and takes no wake lock: its timer pauses while the phone
# sleeps. "Export" writes one text file to Download.
#
# Sourced by ox/common.sh.

DEV_DIR="$STATE_DIR/dev"
: "${PROC:=/proc}" "${SYS:=/sys}"
DEV_LOOK='WARNING: CPU|BUG[: ]|Internal error|Unable to handle|KFENCE|KASAN|CFI failure|Kernel panic|refcount_t|INFO: (task|rcu)|rcu: INFO|Unknown symbol|F2FS-fs|blk_update_request|I/O error'

dev_on() { [ -f "$DEV_DIR/on" ]; }
dev_running() {
  _dp="$(cat "$DEV_DIR/pid" 2>/dev/null)"
  [ -n "$_dp" ] && tr '\0' ' ' < "/proc/$_dp/cmdline" 2>/dev/null | grep -q 'dev-run'
}
dev_start() {
  dev_on || return 0
  dev_running && return 0
  if have setsid; then setsid sh "$MODDIR/ox/oxkm.sh" dev-run </dev/null >/dev/null 2>&1 &
  else nohup sh "$MODDIR/ox/oxkm.sh" dev-run </dev/null >/dev/null 2>&1 & fi
  return 0
}
dev_enable()  { mkdir -p "$DEV_DIR"; : > "$DEV_DIR/on"; dev_start; }
dev_disable() { rm -f "$DEV_DIR/on"; }

# Records belong to one kernel build. A different build starts a fresh set and the
# old one is kept once, so flashing the next kernel does not lose the last result.
dev_prepare() {
  mkdir -p "$DEV_DIR/now"
  _k="$(health_kernel_id)"
  if [ "$(cat "$DEV_DIR/now/kernel" 2>/dev/null)" != "$_k" ]; then
    if [ -s "$DEV_DIR/now/kernel" ]; then
      rm -rf "$DEV_DIR/prev"; mv "$DEV_DIR/now" "$DEV_DIR/prev"; mkdir -p "$DEV_DIR/now"
    fi
    echo "$_k" > "$DEV_DIR/now/kernel"
  fi
  for _x in last events beat; do [ -f "$DEV_DIR/now/$_x" ] || : > "$DEV_DIR/now/$_x"; done
  [ -s "$DEV_DIR/now/since" ] || { dev_booted && date '+%F %H:%M' > "$DEV_DIR/now/since"; }
  return 0
}
# The clock can still read 1970 early in boot, so nothing is dated before this.
dev_booted() { [ "$(getprop sys.boot_completed 2>/dev/null)" = 1 ]; }

# Copy new problems out of the kernel log.
#   events: date|boot|kernel time|what|first driver in the trace (or "kernel")
#   traces: the text itself, at most twice per distinct problem, module lists removed
# The recorder and the WebUI can look at the same moment: one at a time, or a
# problem would be counted twice. A lock left by a killed scan expires.
# The shell itself creates the lock (noclobber), because some mkdir commands report
# success to both sides when two run at once.
dev_scan() {
  mkdir -p "$DEV_DIR"
  [ -n "$(find "$DEV_DIR/busy" -mmin +1 2>/dev/null)" ] && rm -f "$DEV_DIR/busy"
  _w=0
  until ( set -C; echo $$ > "$DEV_DIR/busy" ) 2>/dev/null; do _w=$((_w+1)); [ "$_w" -gt 5 ] && return 0; sleep 1; done
  _dev_scan
  rm -f "$DEV_DIR/busy"
  return 0
}
_dev_scan() {
  dev_prepare
  _d="$DEV_DIR/now"
  # Cheap look first; the full pass below only runs when there is something to read.
  dmesg 2>/dev/null | grep -qE "$DEV_LOOK" || return 0
  _bid="$(cut -c1-8 "$PROC/sys/kernel/random/boot_id" 2>/dev/null)"
  _last=0; _now="early boot"; dev_booted && _now="$(date '+%F %H:%M')"
  read -r _lb _lt < "$_d/last" 2>/dev/null && [ "$_lb" = "$_bid" ] && _last="$_lt"
  [ "$(wc -c < "$_d/events" 2>/dev/null || echo 0)" -gt 200000 ] && return 0
  dmesg 2>/dev/null | awk -v last="$_last" -v bid="$_bid" -v now="$_now" -v d="$_d" '
    function flush_block() {
      if (!inb) return
      print now "|" bid "|" t0 "|" title "|" by >> (d "/events")
      if (seen[title]++ < 2) printf "== %s  boot %s\n%s\n", now, bid, buf >> (d "/traces")
      inb = 0
    }
    function single(m) {
      gsub(/\|/, "/", m); m = substr(m, 1, 160); k = m; gsub(/[0-9]+/, "#", k)
      if (n1[k]++ < 5) print now "|" bid "|" ts "|" m "|kernel" >> (d "/events")
    }
    BEGIN { while ((getline line < (d "/events")) > 0) { split(line, f, "|"); seen[f[4]]++ } }
    {
      if (!match($0, /^\[ *[0-9]+\.[0-9]+\]/)) next
      ts = substr($0, 2, RLENGTH - 2); gsub(/ /, "", ts)
      if (ts + 0 <= last + 0) next
      newest = ts
      msg = substr($0, RLENGTH + 1); sub(/^\[ *[TC][0-9]+\]/, "", msg); sub(/^ +/, "", msg)
      if (inb) {
        if (msg ~ /^Modules linked in/) { skip = 1; next }
        if (skip) { if (msg ~ /^CPU: /) skip = 0; else next }
        buf = buf $0 "\n"; len++
        if (by == "kernel" && msg ~ /\+0x[0-9a-f]+\/0x[0-9a-f]+ \[/) { by = msg; sub(/^.* \[/, "", by); sub(/[ \]].*$/, "", by) }
        if (msg ~ /end trace/ || len > 110) flush_block()
        next
      }
      if (msg ~ /^WARNING: CPU:|^(kernel )?BUG[: ]|[^A-Za-z_]BUG: |^Internal error|^Unable to handle kernel|KFENCE: |KASAN: |^CFI failure|Kernel panic/) {
        title = msg; sub(/CPU: [0-9]+ PID: [0-9]+ at /, "", title); gsub(/\|/, "/", title); title = substr(title, 1, 160)
        inb = 1; len = 0; skip = 0; by = "kernel"; t0 = ts; buf = $0 "\n"; next
      }
      if (msg ~ /^refcount_t: |INFO: task .* blocked for more|rcu: INFO|Unknown symbol|F2FS-fs.*([Ee]rror|[Cc]orrupt|[Ii]nconsist)|blk_update_request: |I\/O error, dev/) single(msg)
    }
    END { flush_block(); if (newest != "") print bid, newest > (d "/last") }'
}

dev_sample() {
  dev_booted || return 0
  _b="$SYS/class/power_supply/battery"; _s="$SYS/power/suspend_stats"; _f="$DEV_DIR/now/samples"
  echo "$(date +%s)|$(date '+%F %H:%M')|$(cat "$_b/capacity" 2>/dev/null)|$(cat "$_b/status" 2>/dev/null)|$(cat "$_b/temp" 2>/dev/null)|$(cat "$_s/success" 2>/dev/null)|$(cat "$_s/fail" 2>/dev/null)" >> "$_f"
  if [ "$(grep -c . "$_f")" -gt 900 ]; then tail -n 600 "$_f" > "$_f.t" && mv -f "$_f.t" "$_f"; fi
}

# Quietest stretch of 4 hours or more off the charger: "from|to|hours|percent used"
dev_idle() {
  awk -F'|' '$3 ~ /^[0-9]+$/ { if ($4 != "Discharging") { g++; next } if (n && $3 > c[n]) g++; n++; t[n]=$1; w[n]=$2; c[n]=$3; s[n]=g }
    END { best = -1
      for (i = 1; i < n; i++) for (j = i + 1; j <= n && s[j] == s[i]; j++) {
        h = (t[j] - t[i]) / 3600; if (h < 4) continue
        r = (c[i] - c[j]) / h
        if (best < 0 || r < best) { best = r; o = w[i] "|" w[j] "|" sprintf("%.1f", h) "|" (c[i] - c[j]) "|" sprintf("%.1f", r) }
        break
      }
      if (best >= 0) print o }' "${1:-$DEV_DIR/now/samples}" 2>/dev/null
}

# Seconds the phone has been awake: the kernel log clock stops during sleep.
dev_awake() { dmesg 2>/dev/null | tail -n 20 | sed -n 's/^\[ *\([0-9]*\)\..*/\1/p' | tail -n 1; }

# beat: checks done | seconds awake but not watched. A paused recorder must show.
dev_beat() {
  _aw="$(dev_awake)"; _bn=0; _bl=0
  IFS='|' read -r _bn _bl < "$DEV_DIR/now/beat" 2>/dev/null
  if [ -n "$_prev" ] && [ -n "$_aw" ]; then
    _late=$((_aw - _prev - $1))
    [ "$_late" -gt 60 ] && _bl=$((${_bl:-0} + _late))
  fi
  _prev="$_aw"
  echo "$((${_bn:-0} + 1))|${_bl:-0}" > "$DEV_DIR/now/beat"
}

dev_run() {
  dev_on || return 0
  mkdir -p "$DEV_DIR"; echo $$ > "$DEV_DIR/pid"
  # Switched on from the WebUI we would live in the manager app's process group,
  # and Android pauses that with the app. Same move ksud makes for its own work.
  for _g in /acct /dev/cg2_bpf /sys/fs/cgroup /dev/memcg/apps; do
    [ -f "$_g/cgroup.procs" ] && echo $$ >> "$_g/cgroup.procs"
  done 2>/dev/null
  _n=0; _prev=""; _nap=0
  while dev_on && [ "$(cat "$DEV_DIR/pid" 2>/dev/null)" = "$$" ]; do
    dev_scan
    dev_beat "$_nap"
    # the log fills fastest while booting, so look more often at first
    if [ "$_n" -lt 12 ]; then _nap=20; else _nap=180; fi
    [ $((_n % 4)) = 0 ] && dev_sample
    _n=$((_n+1)); sleep "$_nap"
  done
}

# Seen on a healthy CPH2653 (17.0.1.202) and traced to OnePlus or Qualcomm drivers.
# None comes from our patches. Still listed in the export, just not raised as new.
#   slub       stutter tracker asks for memory with two options that do not mix
#   page_alloc camera driver asks for a large block that may not fail, at boot
#   manage     Wi-Fi driver switches a wake interrupt off twice
#   bdev       OnePlus' log writer closes its partition while still holding it
#   sched.h    Qualcomm scheduler module wakes a task inside a task switch
#   sch_generic OnePlus network module reads a queue without the lock
#   hung task  driver threads that wait uninterruptibly by design (load is ~11 idle)
dev_known() {
  case "$1" in
    *mm/slub.c:*"|oplus_bsp_schedinfo"|*mm/page_alloc.c:*"|camera"|*kernel/irq/manage.c:*"|cnss2") return 0 ;;
    *block/bdev.c:*"|oplus_bsp_dfr_kmsg_wb"|*sched/sched.h:*"|sched_walt"|*sch_generic.h:*"|oplus_network_sched") return 0 ;;
    *"INFO: task cpudmof/"*|*"INFO: task osml_monitor:"*|*"INFO: task adci_thread:"*) return 0 ;;
  esac; return 1
}

dev_count() {  # sets _ev_all _ev_known _ev_drv _ev_krn
  _ev_all=0; _ev_known=0; _ev_drv=0; _ev_krn=0
  [ -f "$1" ] || return 0
  while IFS='|' read -r _a _b _c _t _by; do
    [ -n "$_t" ] || continue
    _ev_all=$((_ev_all+1))
    if dev_known "$_t|$_by"; then _ev_known=$((_ev_known+1))
    elif [ "$_by" = kernel ]; then _ev_krn=$((_ev_krn+1))
    else _ev_drv=$((_ev_drv+1)); fi
  done < "$1"
}

dev_status() {
  ui_sec "Developer mode"
  if ! dev_on; then
    ui_row "Recording" "off"
    [ -s "$DEV_DIR/now/kernel" ] || { ui_note "Turn it on before you test a kernel, then export the log when you are done." info; return 0; }
  else
    dev_scan; dev_sample; dev_start
    ui_row "Recording" "on" ok
  fi
  _d="$DEV_DIR/now"
  ui_row "Since" "$(cat "$_d/since" 2>/dev/null)"
  dev_count "$_d/events"
  if [ "$_ev_krn" -gt 0 ]; then ui_row "Kernel problems" "$_ev_krn" bad; else ui_row "Kernel problems" "none" ok; fi
  if [ "$_ev_drv" -gt 0 ]; then ui_row "With a driver in the trace" "$_ev_drv" warn; fi
  [ "$_ev_known" -gt 0 ] && ui_row "Known driver messages" "$_ev_known"
  IFS='|' read -r _bn _bl < "$_d/beat" 2>/dev/null
  if [ "${_bl:-0}" -gt 600 ]; then
    ui_row "Background checks" "${_bn:-0}, but paused for $((_bl/60)) min" warn
    ui_note "Warnings from that time may be missing. Reboot with developer mode on." warn
  else ui_row "Background checks" "${_bn:-0}"; fi
  _i="$(dev_idle)"
  if [ -n "$_i" ]; then ui_row "Quietest battery use" "$(echo "$_i" | awk -F'|' '{print $5 "% per hour (" $4 "% in " $3 " h)"}')"
  else ui_row "Quietest battery use" "needs 4 hours off the charger"; fi
  if [ "$((_ev_krn+_ev_drv))" -gt 0 ]; then
    ui_sec "Latest"
    tail -n 40 "$_d/events" | while IFS='|' read -r _a _b _c _t _by; do dev_known "$_t|$_by" || echo "$_a|$_t|$_by"; done | tail -n 5 |
      while IFS='|' read -r _a _t _by; do ui_note "$_a  $_t  [$_by]" warn; done
  fi
  return 0
}

# Hide what identifies the phone or its networks.
dev_redact() {
  _sn="$(getprop ro.serialno 2>/dev/null | tr -cd 'A-Za-z0-9')"
  [ "${#_sn}" -ge 6 ] || _sn=""
  sed -E -e "s/${_sn:-@no-serial@}/<serial>/g" \
    -e 's/([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}/<mac>/g' \
    -e 's/([0-9A-Fa-f]{1,4}:){4,7}[0-9A-Fa-f]{1,4}/<ipv6>/g' \
    -e 's/([Ss][Ss][Ii][Dd][ :=]+)[^ ,]+/\1<hidden>/g'
}
dev_redact_log() { sed -E -e 's/(^|[^0-9.])[0-9]{1,3}(\.[0-9]{1,3}){3}/\1<ip>/g' -e 's/(addr:? )[0-9]{1,3}(:[0-9]{1,3}){3}/\1<ip>/g' -e 's/([0-9A-Fa-f]{2}:){3}\*\*:\*\*:[0-9A-Fa-f]{2}/<mac>/g' -e 's/[0-9]{15,}/<number>/g'; }

dev_export() {
  ( OX_UI=0; dev_scan; dev_sample ) >/dev/null 2>&1
  _dst="${VSYM_OUT:-/sdcard/Download}/X1-log-$(root_impl)-$(date '+%Y%m%d-%H%M').txt"
  (
    OX_UI=0; _s() { echo; echo "######## $1"; }
    echo "X1 Kernel Manager log, made $(date '+%F %H:%M %Z')"
    echo "module   : $(sed -n 's/^version=//p' "$MODDIR/module.prop")"
    echo "phone    : $(getprop ro.product.model) / $(getprop ro.product.device)"
    echo "firmware : $(getprop ro.build.display.id)"
    echo "kernel   : $(health_kernel_id)"
    echo "root     : $(root_impl_name)"
    echo "uptime   : $(cat "$PROC/uptime") load $(cat "$PROC/loadavg")"
    _s "SUMMARY"; dev_status
    _s "HEALTH"; health_check
    _s "KERNEL ENGINE"; stamp_read
    _s "EVENTS (date|boot|kernel time|what|first driver in trace)"; cat "$DEV_DIR/now/events" 2>/dev/null || echo none
    _s "TRACES"; head -c 200000 "$DEV_DIR/now/traces" 2>/dev/null || echo none
    _s "RESTARTS (boot|date|kernel|reason)"; tail -n 25 "$HEALTH_LOG" 2>/dev/null
    _s "CRASH LOGS (pstore)"; ls -l "$SYS/fs/pstore" 2>/dev/null
    for _p in "$SYS"/fs/pstore/*; do [ -f "$_p" ] && { echo "== ${_p##*/}"; tail -n 300 "$_p"; }; done
    _s "BATTERY AND SLEEP (time|date|%|state|temp x10|sleeps|failed)"; cat "$DEV_DIR/now/samples" 2>/dev/null
    _s "RECORDER"; echo "checks|awake but unwatched s: $(cat "$DEV_DIR/now/beat" 2>/dev/null)"; echo "awake s: $(dev_awake)"; echo "group: $(tr '\n' ' ' < "/proc/$(cat "$DEV_DIR/pid" 2>/dev/null)/cgroup" 2>/dev/null)"
    _s "SLEEP STATS"; for _p in "$SYS"/power/suspend_stats/*; do [ -f "$_p" ] && echo "${_p##*/}: $(cat "$_p" 2>/dev/null)"; done
    _s "TOP WAKE SOURCES (ms held|count|name)"
    for _p in "$SYS"/class/wakeup/*; do [ -r "$_p/total_time_ms" ] && echo "$(cat "$_p/total_time_ms")|$(cat "$_p/active_count")|$(cat "$_p/name")"; done 2>/dev/null | sort -t'|' -rn | head -n 20
    _s "KERNEL THREADS BY CPU TIME, AND STUCK ONES"
    ps -A -o PPID,TIME,S,NAME 2>/dev/null | awk '$1==2 {print $2, $3, $4}' | sort -r | head -n 15
    echo "waiting (D):"; ps -A -o PPID,S,NAME 2>/dev/null | awk '$1==2 && $2 ~ /^D/ {print $3}' | sort | uniq -c | sort -rn | head -n 20
    _s "MEMORY"; head -n 6 "$PROC/meminfo"; cat "$PROC/swaps" "$PROC/pressure/memory" "$SYS/block/zram0/mm_stat" 2>/dev/null
    _s "SUSFS"; susfs_state; susfs_capabilities 2>/dev/null
    _s "INSTALLED ROOT MODULES"; for _p in /data/adb/modules/*/; do [ -d "$_p" ] && echo "$(basename "$_p")$([ -f "$_p/disable" ] && echo ' (off)')"; done
    if [ -s "$DEV_DIR/prev/kernel" ]; then
      _s "PREVIOUS KERNEL"; cat "$DEV_DIR/prev/kernel" "$DEV_DIR/prev/since"; echo "quietest battery use: $(dev_idle "$DEV_DIR/prev/samples")"
      cat "$DEV_DIR/prev/events" 2>/dev/null; head -c 60000 "$DEV_DIR/prev/traces" 2>/dev/null
    fi
    _s "MODULE LOG"; tail -n 60 "$LOG" 2>/dev/null
    _s "KERNEL LOG, LAST 1500 LINES"; dmesg 2>/dev/null | tail -n 1500 | cut -c1-400 | dev_redact_log
    echo; echo "######## END"
  ) 2>&1 | dev_redact > "$_dst"
  if tail -n 1 "$_dst" 2>/dev/null | grep -q END; then
    ui_sec "Exported"; ui_row "Saved to" "$_dst" ok
    ui_note "Serial number, network names and addresses are removed. It still lists your root modules and may name apps, so share it only with people you trust." info
  else ui_note "Could not write $_dst" bad; fi
  return 0
}

dev_clear() { rm -rf "$DEV_DIR/now" "$DEV_DIR/prev"; dev_on && { dev_prepare; }; dev_status; }
