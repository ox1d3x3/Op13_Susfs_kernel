#!/system/bin/sh
# X1 Kernel Manager - health check (v2.19.0)
#
# One report for "is this kernel build good?": identity, root, hiding, recovery
# safety, memory, and whether the phone restarted by itself while you tested it.
# Read-only. One line per boot is appended to health.log; nothing runs in the
# background.
#
# Sourced by ox/common.sh.

HEALTH_LOG="$STATE_DIR/health.log"
HEALTH_BAD_REASON='panic|watchdog|wdog|bark|bite|oops|crash|fatal|thermal'
: "${PROC:=/proc}" "${SYS:=/sys}"

health_kernel_id() { echo "$(uname -r 2>/dev/null) $(uname -v 2>/dev/null)" | tr '|' '/'; }
health_reason() {
  _r="$(getprop sys.boot.reason 2>/dev/null)"
  [ -n "$_r" ] || _r="$(getprop ro.boot.bootreason 2>/dev/null)"
  echo "${_r:-unknown}" | tr '|' '/'
}

# boot-completed: remember this boot (boot id | date | kernel | why it started)
health_note_boot() {
  _id="$(cat "$PROC/sys/kernel/random/boot_id" 2>/dev/null)"
  [ -n "$_id" ] || return 0
  grep -q "^$_id|" "$HEALTH_LOG" 2>/dev/null && return 0
  echo "$_id|$(date '+%F %H:%M')|$(health_kernel_id)|$(health_reason)" >> "$HEALTH_LOG"
  if [ "$(grep -c . "$HEALTH_LOG" 2>/dev/null)" -gt 120 ]; then
    tail -n 60 "$HEALTH_LOG" > "$HEALTH_LOG.tmp" && mv -f "$HEALTH_LOG.tmp" "$HEALTH_LOG"
  fi
  return 0
}

_h_bad=0; _h_warn=0
_h() {  # label value tone
  case "$3" in bad) _h_bad=$((_h_bad+1)) ;; warn) _h_warn=$((_h_warn+1)) ;; esac
  ui_row "$1" "$2" "$3"
}

health_check() {
  _h_bad=0; _h_warn=0
  health_note_boot

  ui_sec "Kernel"
  rel="$(uname -r 2>/dev/null)"
  case "$rel" in
    *+*)  _h "Version string" "$rel (has a +, stock does not)" bad ;;
    *-4k) _h "Version string" "$rel" ok ;;
    *)    _h "Version string" "$rel (stock ends in -4k)" warn ;;
  esac
  ui_row "Built" "$(uname -v 2>/dev/null)"

  ui_sec "Root and hiding"
  _d="$(root_impl)"
  if [ "$_d" = "unknown" ]; then _h "Root driver" "not recognised" warn; else _h "Root driver" "$(root_impl_name)" ok; fi
  _s="$(susfs_state)"
  case "$_s" in active*) _h "SUSFS" "$_s" ok ;; *) _h "SUSFS" "$_s" bad ;; esac
  _se="$(getenforce 2>/dev/null)"
  case "$_se" in Enforcing) _h "SELinux" "enforcing" ok ;; *) _h "SELinux" "${_se:-unreadable}" bad ;; esac
  if kcfg_prepare; then
    if kcfg_has CONFIG_BBG; then _h "Baseband Guard" "on" ok; else _h "Baseband Guard" "not in this kernel" warn; fi
    if kcfg_has CONFIG_BBG_BLOCK_RECOVERY; then _h "Recovery updates" "blocked by Baseband Guard" bad; fi
  fi

  ui_sec "Recovery safety" "what makes a custom recovery hang"
  # One vendor module that cannot load is skipped by Android but stops recovery.
  _u="$(dmesg 2>/dev/null | sed -n 's/.*\] *\([A-Za-z0-9_]*\): Unknown symbol \([A-Za-z0-9_]*\).*/\1:\2/p' | sort -u)"
  if ! dmesg >/dev/null 2>&1; then _h "Vendor modules" "kernel log not readable" warn
  elif [ -n "$_u" ]; then
    _h "Vendor modules" "$(echo "$_u" | grep -c .) missing kernel symbol(s)" bad
    ui_chips "Missing" "$(echo "$_u" | tr '\n' ' ')" bad
  else _h "Vendor modules" "no missing symbols in the kernel log" ok; fi
  if grep -q '^oplus_bsp_zram_opt ' "$PROC/modules" 2>/dev/null; then _h "OnePlus ZRAM module" "loaded" ok
  else _h "OnePlus ZRAM module" "not loaded (only firmware 17.0.1.202 and later has it)" warn; fi

  ui_sec "Memory and storage"
  if grep -q 'zram0' "$PROC/swaps" 2>/dev/null; then _h "ZRAM swap" "on ($(zram_cur_algo))" ok
  else _h "ZRAM swap" "off" bad; fi
  ui_row "I/O scheduler" "$(det_iosched_runtime)"

  ui_sec "Stability" "since this kernel was installed"
  _k="$(health_kernel_id)"
  _boots="$(awk -F'|' -v k="$_k" '$3==k' "$HEALTH_LOG" 2>/dev/null)"
  _n="$(printf '%s\n' "$_boots" | grep -c .)"
  _c="$(printf '%s\n' "$_boots" | awk -F'|' '{print $4}' | grep -ciE "$HEALTH_BAD_REASON")"
  ui_row "First seen" "$(printf '%s\n' "$_boots" | head -1 | cut -d'|' -f2)"
  ui_row "Boots recorded" "$_n"
  if [ "$_c" = 0 ]; then _h "Crash restarts" "none" ok
  else
    _h "Crash restarts" "$_c" bad
    ui_note "Last: $(printf '%s\n' "$_boots" | grep -iE "\|[^|]*($HEALTH_BAD_REASON)[^|]*\$" | tail -1 | cut -d'|' -f2,4 | tr '|' ' ')" bad
  fi
  _p="$(ls "$SYS/fs/pstore" 2>/dev/null | grep -c .)"
  if [ "$_p" -gt 0 ]; then ui_note "The kernel saved $_p log file(s) from an earlier boot in /sys/fs/pstore. If a crash is listed here, copy them before rebooting." info; fi
  ui_row "Up for" "$(fmt_uptime)"
  _ss="$SYS/power/suspend_stats"
  if [ -r "$_ss/success" ]; then
    ui_row "Deep sleep" "$(cat "$_ss/success") times, $(cat "$_ss/fail" 2>/dev/null || echo 0) failed attempts"
  fi

  ui_sec "Result"
  if [ "$_h_bad" -gt 0 ]; then ui_tile "Health" "$_h_bad problem(s)" "see the red lines" bad
  elif [ "$_h_warn" -gt 0 ]; then ui_tile "Health" "Good" "$_h_warn thing(s) to look at" warn
  else ui_tile "Health" "Good" "all checks passed" ok; fi
  return 0
}

# Kernel symbols this firmware's own modules need from the kernel. Run it after an
# OTA and commit the file to the kernel repo: the build then refuses to finish if
# one is missing, which is what hung AERA after 17.0.1.202.
vendor_symbols_save() {
  _tb="$(_ox_tb)"
  if ! { [ -n "$_tb" ] && "$_tb" readelf --help >/dev/null 2>&1; }; then
    ui_note "This phone's toybox has no readelf, so the list cannot be made here." bad; return 0
  fi
  _raw="$STATE_DIR/.vsym"; _m=0; : > "$_raw"
  for _ko in $(find ${VSYM_DIRS:-/vendor_dlkm /vendor/lib/modules /odm_dlkm /system_dlkm} -name '*.ko' 2>/dev/null); do
    "$_tb" readelf -sW "$_ko" 2>/dev/null >> "$_raw" && _m=$((_m+1))
  done
  if [ "$_m" = 0 ]; then rm -f "$_raw"; ui_note "No vendor modules could be read." bad; return 0; fi
  _name="$(getprop ro.build.display.id 2>/dev/null | tr -c 'A-Za-z0-9._\n' '_')"
  _dst="${VSYM_OUT:-/sdcard/Download}/vendor-symbols-${_name:-unknown}.txt"
  # needed by some module, and not provided by another module
  if awk '$1 ~ /^[0-9]+:$/ && NF>=8 {
         if ($7=="UND") need[$8]=1; else if ($5=="GLOBAL" || $5=="WEAK") have[$8]=1 }
       END { for (s in need) if (!(s in have)) print s }' "$_raw" | sort > "$_dst"; then
    ui_sec "Vendor symbols"
    ui_row "Modules read" "$_m" ok
    ui_row "Kernel symbols needed" "$(grep -c . "$_dst")" ok
    ui_row "Saved to" "$_dst"
  else ui_note "Could not write $_dst" bad; fi
  rm -f "$_raw"
  return 0
}
