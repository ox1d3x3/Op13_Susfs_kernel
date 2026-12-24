#!/system/bin/sh
# X1 Kernel Manager (OP13) - command entry
# v2.16.1 - BakaSU / SukiSU Nova manager + SUSFS v2.4.0 privacy + integrity + app optimisation

# v2.16.1: Android's /system/bin/sh (mksh) does 32-bit arithmetic, so any byte
# count above 2 GB silently wraps (e.g. storage "1%" instead of 57%). The WebUI
# and adb run us under mksh; boot scripts already run under the root manager's
# 64-bit busybox ash. Re-run ourselves under that busybox when this shell is
# 32-bit. Byte maths below also goes through awk, so it is right either way.
if [ -z "${OX_REEXEC:-}" ] && [ "$((2147483647 + 1))" -lt 0 ] 2>/dev/null; then
  for _bb in /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox /data/adb/magisk/busybox; do
    [ -x "$_bb" ] && OX_REEXEC=1 exec "$_bb" sh "$0" "$@"
  done
fi
. /data/adb/modules/ox_op13_kernel_manager/ox/common.sh 2>/dev/null || exit 0

PROFILE_DEFAULT="balanced"
ZRAM_DEFAULT="lz4"

wait_boot_completed() {
  i=0
  while [ $i -lt 60 ]; do
    [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] && return 0
    i=$((i+1))
    sleep 1
  done
  return 1
}

write_if() { f="$1"; v="$2"; [ -e "$f" ] && echo "$v" > "$f" 2>/dev/null || true; }
write_sysctl() { k="$1"; v="$2"; f="/proc/sys/$(echo "$k" | tr . /)"; [ -e "$f" ] && echo "$v" > "$f" 2>/dev/null || true; }
read_sysctl() { f="/proc/sys/$(echo "$1" | tr . /)"; [ -r "$f" ] && cat "$f" 2>/dev/null | tr -d '\r'; }

profile_norm() {
  case "${1:-balanced}" in
    stock|stocklike|daily|balanced) echo "balanced" ;;
    perf|performance|gaming|game) echo "performance" ;;
    saver|battery) echo "battery" ;;
    *) echo "balanced" ;;
  esac
}

have_adios() {
  for q in /sys/block/*/queue/scheduler; do
    [ -r "$q" ] || continue
    grep -qw "adios" "$q" 2>/dev/null && return 0
  done
  return 1
}

set_io_scheduler() {
  target="$1"
  changed=0
  for q in /sys/block/*/queue/scheduler; do
    [ -w "$q" ] || continue
    cur="$(cat "$q" 2>/dev/null)"
    echo "$cur" | grep -qw "$target" || continue
    echo "$target" > "$q" 2>/dev/null && changed=$((changed+1)) || true
  done
  log "IO: scheduler prefer=$target changed=$changed"
}

set_read_ahead_kb() {
  kb="$1"
  for r in /sys/block/*/queue/read_ahead_kb; do
    [ -e "$r" ] || continue
    case "$r" in
      */loop*|*/ram*|*/zram*) continue ;;
    esac
    write_if "$r" "$kb"
  done
  log "IO: read_ahead_kb=$kb"
}

tcp_available_has() {
  cc="$1"
  [ -r /proc/sys/net/ipv4/tcp_available_congestion_control ] || return 1
  grep -qw "$cc" /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null
}

set_tcp_cc() {
  target="${1:-auto}"
  [ "$target" = "auto" ] && return 0
  [ -w /proc/sys/net/ipv4/tcp_congestion_control ] || return 0
  tcp_available_has "$target" || { log "TCP: cc '$target' unavailable"; return 1; }
  echo "$target" > /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null || true
  log "TCP: congestion_control=$target"
}

apply_schedutil_profile() {
  prof="$1"
  for p in /sys/devices/system/cpu/cpufreq/policy*/schedutil; do
    [ -d "$p" ] || continue
    case "$prof" in
      battery)
        write_if "$p/up_rate_limit_us" 10000
        write_if "$p/down_rate_limit_us" 1000
        write_if "$p/iowait_boost_enable" 0
        ;;
      balanced)
        # Stock-like: restore first, then keep mild responsiveness if nodes exist.
        write_if "$p/up_rate_limit_us" 4000
        write_if "$p/down_rate_limit_us" 4000
        write_if "$p/iowait_boost_enable" 1
        ;;
      performance)
        write_if "$p/up_rate_limit_us" 500
        write_if "$p/down_rate_limit_us" 12000
        write_if "$p/iowait_boost_enable" 1
        ;;
    esac
  done
}

apply_cpu_boost_profile() {
  prof="$1"
  case "$prof" in
    battery)
      write_if /sys/module/cpu_boost/parameters/input_boost_enabled 0
      write_if /sys/module/cpu_boost/parameters/boost_ms 0
      write_if /sys/module/cpu_boost/parameters/input_boost_freq "0"
      ;;
    balanced)
      # Avoid forcing high boost on stock-like mode. Restore handles real defaults.
      ;;
    performance)
      write_if /sys/module/cpu_boost/parameters/input_boost_enabled 1
      write_if /sys/module/cpu_boost/parameters/boost_ms 350
      ;;
  esac
}

apply_vm_profile() {
  prof="$1"
  case "$prof" in
    battery)
      write_sysctl vm.swappiness 80
      write_sysctl vm.dirty_background_ratio 5
      write_sysctl vm.dirty_ratio 15
      ;;
    balanced)
      write_sysctl vm.swappiness 100
      write_sysctl vm.dirty_background_ratio 10
      write_sysctl vm.dirty_ratio 20
      ;;
    performance)
      write_sysctl vm.swappiness 120
      write_sysctl vm.dirty_background_ratio 10
      write_sysctl vm.dirty_ratio 25
      ;;
  esac
}

apply_profile_zram_policy() {
  prof="$1"
  link="$(cfg_get profile_zram_link "1")"
  [ "$link" = "1" ] || [ "$link" = "true" ] || [ "$link" = "On" ] || return 0

  case "$prof" in
    battery)
      cfg_set zram_alg lz4
      cfg_set zram_size 8589934592
      cfg_set zram_force 1
      ;;
    balanced)
      cfg_set zram_alg lz4
      cfg_set zram_size auto
      cfg_set zram_force 1
      ;;
    performance)
      cfg_set zram_alg lz4
      cfg_set zram_size auto
      cfg_set zram_force 1
      ;;
  esac
  # Honour the ZRAM on/off switch: if OFF, this resolves to "system" and the
  # profile will not force lz4 back on.
  apply_zram_mode_early "$(zram_effective_alg)" || true
}

apply_profile() {
  prof="$(profile_norm "$1")"
  log "PROFILE: applying $prof"
  capture_orig_once || true

  # v0.6.3 FIX: always restore captured stock values FIRST, then layer this
  # profile's deltas on top. Previously only "balanced" did this, so switching
  # battery -> performance left input_boost_freq pinned at 0 (battery's value)
  # while input_boost_enabled was set to 1 -- boost "on" but clamped to 0,
  # silently crippling the performance profile. Reset-then-apply makes every
  # profile switch deterministic regardless of what ran before it.
  restore_orig || true

  case "$prof" in
    balanced)
      apply_schedutil_profile balanced
      apply_vm_profile balanced
      if have_adios; then set_io_scheduler adios; fi
      set_read_ahead_kb 256
      ;;
    battery)
      apply_schedutil_profile battery
      apply_cpu_boost_profile battery
      apply_vm_profile battery
      set_io_scheduler mq-deadline || true
      set_read_ahead_kb 128
      ;;
    performance)
      apply_schedutil_profile performance
      apply_cpu_boost_profile performance
      apply_vm_profile performance
      if have_adios; then set_io_scheduler adios; else set_io_scheduler mq-deadline || true; fi
      set_read_ahead_kb 512
      ;;
  esac

  tcp_target="$(cfg_get tcp_cc "auto")"
  set_tcp_cc "$tcp_target" || true
  apply_profile_zram_policy "$prof" || true
}

# ---- status / detection ----
det_ttl_target() {
  if [ -r /proc/net/ip_tables_targets ] && grep -qw "TTL" /proc/net/ip_tables_targets 2>/dev/null; then echo "enabled"; return; fi
  kcfg_yn CONFIG_NETFILTER_XT_TARGET_TTL
}

det_ttl_match() {
  if [ -r /proc/net/ip_tables_matches ] && grep -qw "ttl" /proc/net/ip_tables_matches 2>/dev/null; then echo "enabled"; return; fi
  kcfg_yn CONFIG_NETFILTER_XT_MATCH_TTL
}

det_bbr_support() {
  if [ -r /proc/sys/net/ipv4/tcp_available_congestion_control ] && grep -qw "bbr" /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null; then echo "enabled"; return; fi
  kcfg_yn CONFIG_TCP_CONG_BBR
}

det_bbr_current() { [ -r /proc/sys/net/ipv4/tcp_congestion_control ] && cat /proc/sys/net/ipv4/tcp_congestion_control 2>/dev/null | tr -d '\r'; }

det_bbg() {
  for sym in CONFIG_BBG CONFIG_BASEBAND_GUARD CONFIG_BASEBAND_GUARDIAN CONFIG_OPLUS_BBG CONFIG_ONEPLUS_BBG CONFIG_BASEBANDGUARD; do
    v="$(kcfg_yn "$sym")"
    [ "$v" = "enabled" ] && { echo "enabled (${sym})"; return; }
  done
  m="$(kcfg_any 'BBG|BASEBAND|BANDGUARD|GUARD' 2>/dev/null | tr -d '\n' | head -n 1)"
  if [ -n "$m" ]; then
    sym="$(echo "$m" | cut -d= -f1)"; val="$(echo "$m" | cut -d= -f2)"
    case "$val" in y|m) echo "enabled (${sym})";; *) echo "disabled (${sym})";; esac
    return
  fi
  for d in /sys/module/*; do
    bn="$(basename "$d" 2>/dev/null)"
    echo "$bn" | grep -qiE '(^|_)bbg($|_)|baseband|bandguard' && { echo "enabled (runtime:${bn})"; return; }
  done
  echo "unknown"
}

zram_status_block_safe() {
  if [ -r /sys/block/zram0/comp_algorithm ]; then
    line="$(cat /sys/block/zram0/comp_algorithm 2>/dev/null | tr -d '\r')"
    cur="$(echo "$line" | awk '{for(i=1;i<=NF;i++) if($i ~ /^\[/){gsub(/[\[\]]/,"",$i); print $i; exit}}')"
    sup="$(echo "$line" | tr ' ' '\n' | tr -d '[]' | tr '\n' ' ' | sed 's/  */ /g')"
    ui_row "Compressor" "${cur:-unknown}" ok
    ds="$(cat /sys/block/zram0/disksize 2>/dev/null)"; [ -n "$ds" ] && ui_row "Size" "$(fmt_bytes_gb "$ds")"
    sw="$(grep -E '(^|[[:space:]])/dev/(block/)?zram0([[:space:]]|$)' /proc/swaps 2>/dev/null | head -n1)"
    if [ -n "$sw" ]; then
      used_k="$(echo "$sw" | awk '{print $4}')"; size_k="$(echo "$sw" | awk '{print $3}')"
      ui_row "Swap" "active, $(awk -v k="$used_k" 'BEGIN{printf "%.1f GB", k/1048576}') in use" ok
    else
      ui_row "Swap" "inactive" bad
    fi
    ui_chips "Supported" "$sup"
  else
    ui_row "ZRAM" "/sys/block/zram0 not present" bad
  fi
}

update_override_desc() {
  prof="$(cfg_get profile "$PROFILE_DEFAULT")"
  zalg="$(cfg_get zram_alg "$ZRAM_DEFAULT")"
  zsize_setting="$(cfg_get zram_size "auto")"
  zsize_h="$(fmt_zram_size_desc "$zsize_setting")"
  cmode="$(cfg_get charge_mode "normal")"
  sus="$(kcfg_yn CONFIG_KSU_SUSFS)"
  case "$sus" in enabled) sus_icon="✅" ;; *) sus_icon="?" ;; esac
  txt="Profile: ${prof} | ZRAM: ${zalg}/${zsize_h} | Charge: ${cmode} | SUSFS: ${sus_icon}"
  if have ksud; then ksud module config set override.description "$txt" >/dev/null 2>&1 || true; fi
}

status_text() {
  ui_sec "Module settings" "X1 Kernel Manager v$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)"
  ui_row "Profile" "$(cfg_get profile "$PROFILE_DEFAULT")"
  ui_row "ZRAM compressor" "$(zram_enable_state)"
  zs="$(cfg_get zram_size "auto")"
  zsr="$(cat /sys/block/zram0/disksize 2>/dev/null)"
  if [ -n "$zsr" ] && { [ -z "$zs" ] || [ "$zs" = "orig" ] || [ "$zs" = "auto" ]; }; then zsh="$(fmt_bytes_gb "$zsr")"; else zsh="$(fmt_bytes_gb "$zs")"; fi
  ui_row "ZRAM size" "${zsh} (${zs})"
  ui_row "Profile drives ZRAM" "$(case "$(cfg_get profile_zram_link 1)" in 1|true|on) echo yes;; *) echo no;; esac)"
  ui_row "TCP target" "$(cfg_get tcp_cc "auto")"
  ui_row "Charge mode" "$(cfg_get charge_mode "normal")"
  ui_row "RAM Expansion" "$(ram_expand_state)" "$(case "$(ram_expand_state)" in on*) echo ok;; pending*) echo warn;; esac)"

  ui_sec "ZRAM" "compressed swap in RAM"
  zram_status_block_safe

  ui_sec "Root & hiding"
  ui_row "Root driver" "$(root_impl_name)"
  ss="$(susfs_state)"; ui_row "SUSFS" "$ss" "$(case "$ss" in active*) echo ok;; *) echo bad;; esac)"
  for f in selinux_hide su_compat kernel_umount; do
    v="$(feature_value "$f")"
    case "$v" in 1) ui_row "$f" "on" ok;; 0) ui_row "$f" "off";; *) ui_row "$f" "${v:-unknown}";; esac
  done
  ui_row "Mount hide" "$(case "$(cfg_get mount_hide 1)" in 1) echo on;; *) echo off;; esac)" "$(tone_onoff "$(cfg_get mount_hide 1)")"
  cfgs="$(susfs_configurators)"; ui_chips "SUSFS configurators" "$cfgs"
  if cw="$(susfs_conflict_warning)"; then ui_note "$cw" bad; fi

  ui_sec "Kernel features" "detected from the running kernel"
  _on=""; _off=""
  for kv in "SUSFS:$(kcfg_yn CONFIG_KSU_SUSFS)" "BBR:$(det_bbr_support)" "ADIOS:$(kcfg_yn CONFIG_MQ_IOSCHED_ADIOS)" \
            "TTL:$(det_ttl_target)" "IP_SET:$(kcfg_yn CONFIG_IP_SET)" "Re-Kernel:$(kcfg_yn CONFIG_REKERNEL)" \
            "KPM:$(kcfg_yn CONFIG_KPM)"; do
    case "${kv#*:}" in enabled*) _on="$_on ${kv%%:*}";; *) _off="$_off ${kv%%:*}";; esac
  done
  ui_chips "Built in" "$_on" ok
  [ -n "$_off" ] && ui_chips "Not built" "$_off"
  bbg="$(det_bbg)"; ui_row "Baseband Guard" "$bbg" "$(case "$bbg" in enabled*) echo ok;; esac)"
  ui_row "I/O scheduler" "$(det_iosched_runtime)"
  curcc="$(det_bbr_current)"; [ -n "$curcc" ] && ui_row "TCP congestion" "$curcc"
  thp="$(cat /sys/kernel/mm/transparent_hugepage/enabled 2>/dev/null | sed -n 's/.*\[\([^]]*\)\].*/\1/p')"
  [ -n "$thp" ] && ui_row "Transparent hugepages" "$thp"
  if kcfg_prepare; then ui_row "Config source" "$(cat "$KCFG_SRC_FILE" 2>/dev/null | tr -d '\r')"; fi

  ui_sec "Charging control"
  ui_row "Mode" "$(cfg_get charge_mode "normal")"
  if [ -f "$STATE_DIR/charge.node" ]; then nn="$(cat "$STATE_DIR/charge.node" 2>/dev/null | tr -d '\r')"; else nn="$(charge_nodes_detect | tr -d '\r')"; fi
  nn="$(echo "$nn" | sed 's/ *-$//; s/^none$//')"
  ui_row "Control node" "${nn:-none found}"
}

# v0.8.0: hardening summary -- one place to see every hiding-related switch.
# v1.2.0 / v2.15.0: Dashboard device information, as cards.
fmt_uptime() {
  u="$(cut -d. -f1 /proc/uptime 2>/dev/null)"; [ -z "$u" ] && { echo "?"; return; }
  d=$((u/86400)); h=$(((u%86400)/3600)); m=$(((u%3600)/60))
  if [ $d -gt 0 ]; then echo "${d}d ${h}h"; else echo "${h}h ${m}m"; fi
}
cmd_deviceinfo() {
  rel="$(uname -r 2>/dev/null)"
  mt_k="$(awk '/MemTotal/{print $2}' /proc/meminfo 2>/dev/null)"; ma_k="$(awk '/MemAvailable/{print $2}' /proc/meminfo 2>/dev/null)"
  ui_sec "Overview"
  ui_tile "Android" "$(getprop ro.build.version.release 2>/dev/null)" "$(getprop ro.build.display.id 2>/dev/null | sed 's/^[A-Z0-9]*_//')"
  ui_tile "Kernel" "${rel%%-*}" "GKI · $(root_impl_name)"
  ui_tile "Uptime" "$(fmt_uptime)" "$(cut -d' ' -f1 /proc/loadavg 2>/dev/null) load"
  ui_tile "Modules" "$(ls -1d /data/adb/modules/*/ 2>/dev/null | wc -l | tr -d ' ')" "installed"

  ui_sec "Device"
  ui_row "Model" "$(getprop ro.product.model 2>/dev/null) ($(getprop ro.product.device 2>/dev/null))"
  ui_row "Build" "$(getprop ro.build.id 2>/dev/null) · SDK $(getprop ro.build.version.sdk 2>/dev/null)"
  ui_row "Security patch" "$(getprop ro.build.version.security_patch 2>/dev/null)"

  ui_sec "Kernel"
  ui_row "Release" "$rel" "$(case "$rel" in *+*) echo warn;; *) echo ok;; esac)"
  ui_row "Arch" "$(uname -m 2>/dev/null)"
  se="$(getenforce 2>/dev/null || echo unknown)"; ui_row "SELinux" "$se" "$(tone_onoff "$se" bad)"
  ss="$(susfs_state)"; ui_row "SUSFS" "$ss" "$(case "$ss" in active*) echo ok;; *) echo bad;; esac)"
  vb="$(getprop ro.boot.verifiedbootstate 2>/dev/null)"; ui_row "Boot state" "${vb:-unknown}" "$(case "$vb" in green) echo ok;; *) echo warn;; esac)"

  ui_sec "Root"
  ui_row "Driver" "$(root_impl_name)"
  kb="$(ksud_bin)"
  if [ -n "$kb" ]; then ui_row "ksud" "$("$kb" -V 2>/dev/null | head -1 | sed 's/^ksud //')"; else ui_row "ksud" "not found" bad; fi

  ui_sec "Memory & storage"
  if [ -n "$mt_k" ] && [ -n "$ma_k" ]; then
    up="$(awk -v t="$mt_k" -v a="$ma_k" 'BEGIN{printf "%d", (t-a)*100/t}')"
    ui_bar "RAM" "$up" "$(awk -v a="$ma_k" -v t="$mt_k" 'BEGIN{printf "%.1f / %.1f GB used", (t-a)/1048576, t/1048576}')" "$( [ $up -ge 90 ] && echo warn)"
  fi
  sw="$(grep -E 'zram0' /proc/swaps 2>/dev/null | head -1)"
  if [ -n "$sw" ]; then
    sk="$(echo "$sw" | awk '{print $3}')"; uk="$(echo "$sw" | awk '{print $4}')"
    [ "${sk:-0}" -gt 0 ] 2>/dev/null && ui_bar "ZRAM ($(zram_cur_algo))" "$(awk -v u="$uk" -v s="$sk" 'BEGIN{printf "%d", u*100/s}')" "$(awk -v u="$uk" -v s="$sk" 'BEGIN{printf "%.1f / %.1f GB used", u/1048576, s/1048576}')"
  else
    ui_row "ZRAM swap" "inactive" bad
  fi
  df_l="$(df -k /data 2>/dev/null | awk 'NR==2{print $2" "$3" "$4}')"
  if [ -n "$df_l" ]; then
    set -- $df_l
    ui_bar "Storage" "$(awk -v t="$1" -v f="$3" 'BEGIN{printf "%d", (t-f)*100/t}')" "$(awk -v f="$3" -v t="$1" 'BEGIN{printf "%.0f / %.0f GB used", (t-f)/1048576, t/1048576}')"
  fi
}

# v1.6.0: exportable diagnostic bundle. Everything needed to debug a
# "toggle does nothing" report, in one paste-able block.
# v1.7.0: dedicated `su` troubleshooter.
# The kernel only reveals /system/bin/su to UIDs in the KSU allowlist:
#   sucompat.c: if (!ksu_is_allow_uid_for_current(current_uid().val)) return false;
# So "No su program found" in an app usually means that app is NOT granted root
# in the manager -- not that su_compat is off.
# v1.8.0: read the real KSU allowlist.
# The kernel persists granted apps to /data/adb/ksu/.allowlist (binary: u32 magic
# 0x7f4b5355 'KSU', u32 version, then per-app profile records containing the
# package name as text and its uid). We do not parse the struct layout (it can
# change); we grep the readable package strings and report the uids present.
allowlist_check() {
  al="/data/adb/ksu/.allowlist"
  if [ ! -f "$al" ]; then
    echo "  allowlist file : MISSING ($al)"
    echo "  -> no app has ever been granted, or ksud could not persist it."
    return 0
  fi
  echo "  allowlist file : $(wc -c < "$al" 2>/dev/null | tr -d ' ') bytes"
  pkgs="$(strings "$al" 2>/dev/null | grep -E '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$' | sort -u)"
  if [ -z "$pkgs" ]; then
    pkgs="$(tr -c '[:print:]' '\n' < "$al" 2>/dev/null | grep -E '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$' | sort -u)"
  fi
  if [ -n "$pkgs" ]; then
    echo "  packages in allowlist:"
    echo "$pkgs" | sed 's/^/    /'
  else
    echo "  (could not read package names; file may be empty)"
  fi
  if echo "$pkgs" | grep -qx "com.termux"; then
    echo "  com.termux     : package name PRESENT"
  else
    echo "  com.termux     : package name ABSENT"
  fi
}

# v2.0.0: the kernel authorises by UID, not by package name.
#   __ksu_is_allow_uid_for_current(current_uid().val)
# The allowlist record stores curr_uid (u32) next to the package name, so a
# package that was REINSTALLED keeps its name in the file while the stored uid
# is stale -> stat still redirects (no uid check) but execve refuses (uid check),
# which is exactly "su found but cannot execute: required file not found".
# Scan the file for the uid as a little-endian u32.
uid_in_allowlist() {
  want="$1"; al="/data/adb/ksu/.allowlist"
  [ -f "$al" ] || { echo "unknown (no allowlist)"; return 0; }
  [ -z "$want" ] && { echo "unknown (no uid)"; return 0; }
  if od -An -tu4 -w4 -v "$al" 2>/dev/null | tr -d ' ' | grep -qx "$want"; then
    echo "YES"
  else
    echo "NO"
  fi
}

allowlist_uids() {
  al="/data/adb/ksu/.allowlist"
  [ -f "$al" ] || { echo "  (no allowlist)"; return 0; }
  echo "  app uids present in allowlist:"
  od -An -tu4 -w4 -v "$al" 2>/dev/null | tr -d ' ' \
    | awk '$1>=10000 && $1<20000' | sort -un | tr '\n' ' ' | sed 's/^/    /'
  echo ""
}

cmd_sucheck() {
  echo "===== su troubleshooter ====="
  echo "su_compat feature : $(feature_get su_compat)"
  echo ""
  echo "-- /system/bin/su visibility (NOTE: this check runs as root;"
  echo "   sucompat deliberately does not serve uid 0, so 'no' here is normal) --"
  if [ -e /system/bin/su ]; then echo "  /system/bin/su : visible"; else echo "  /system/bin/su : NOT visible"; fi
  if [ -x /system/bin/su ]; then echo "  executable     : yes"; else echo "  executable     : no"; fi
  echo ""
  echo "-- Termux -- "
  tp="/data/data/com.termux/files/usr/bin/su"
  if [ -e "$tp" ]; then
    echo "  Termux ships its own su wrapper at:"
    echo "    $tp"
    echo "  That wrapper probes a fixed list of paths and prints"
    echo "    'No su program found on this device'"
    echo "  when none answer. The kernel only answers for ALLOWED uids, so this"
    echo "  message means Termux is (still) not granted root in the manager."
  else
    echo "  Termux su wrapper not found (Termux may not be installed)."
  fi
  tu="$(stat -c %u /data/data/com.termux 2>/dev/null)"
  [ -n "$tu" ] && echo "  Termux UID     : $tu"
  pmu="$(pm list packages -U com.termux 2>/dev/null | sed -n 's/.*uid://p')"
  [ -n "$pmu" ] && echo "  UID per pm     : $pmu"
  if [ -n "$tu" ] && [ -n "$pmu" ] && [ "$tu" != "$pmu" ]; then
    echo "  *** UID MISMATCH (data dir $tu vs package manager $pmu) ***"
  fi
  echo ""
  echo "-- KSU allowlist (the thing that actually gates su) --"
  allowlist_check
  echo ""
  echo "-- UID AUTHORISATION (what the kernel actually checks) --"
  tuid="${tu:-$pmu}"
  echo "  Termux uid            : ${tuid:-unknown}"
  echo "  uid present in allowlist: $(uid_in_allowlist "$tuid")"
  allowlist_uids
  echo "  IMPORTANT: presence of the uid is NOT a grant. The kernel needs"
  echo "  uid == curr_uid AND allow_su == true. See the ROOT GRANT section."
  echo "  NOTE: stat/faccessat hooks do NOT check the uid, so /system/bin/su can"
  echo "  LOOK present while execve is refused. If the uid above is NO, that is"
  echo "  the cause -- re-grant Termux so its CURRENT uid is written."
  echo ""
  echo "-- ROOT GRANT (allow_su) -- THE ACTUAL GATE --"
  # The kernel requires BOTH conditions:
  #   if (uid == p->profile.curr_uid && p->profile.allow_su)
  # The allowlist holds EVERY app that has a profile, not only granted ones, so
  # a uid being present proves nothing. ksud can report the real grant:
  kb="$(ksud_bin)"
  if [ -n "$kb" ]; then
    # ksud only exposes get-sepolicy; a ROOT profile exists only when the app
    # actually has allow_su, so this is a usable proxy for "is it granted".
    pr="$("$kb" profile get-sepolicy com.termux 2>&1)"
    if [ -n "$pr" ]; then echo "$pr" | sed 's/^/    /'; else echo "    (no output -- likely no root profile => NOT granted)"; fi
  fi
  echo ""
  echo "  Kernel rejects a profile write when its ABI version differs. Check for:"
  dmp="$(dmesg 2>/dev/null | grep -iE "Unsupported profile version|invalid app_profile" | tail -5)"
  if [ -n "$dmp" ]; then
    echo "$dmp" | sed 's/^/    /'
    echo "    *** The manager cannot save grants: profile ABI mismatch. ***"
    echo "    The driver here expects KSU_APP_PROFILE_VER = 4."
  else
    echo "    (no profile-version rejections in dmesg)"
  fi
  echo ""
  echo "-- WHICH APPS ACTUALLY HAVE ROOT (allow_su) --"
  # Being in the allowlist only means "has a profile". A ROOT profile (sepolicy)
  # exists only when allow_su is true, so this separates granted from listed.
  kb2="$(ksud_bin)"
  if [ -n "$kb2" ] && [ -f /data/adb/ksu/.allowlist ]; then
    granted=0; listed=0
    for pkg in $(strings /data/adb/ksu/.allowlist 2>/dev/null \
        | grep -E '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$' | sort -u); do
      listed=$((listed+1))
      if "$kb2" profile get-sepolicy "$pkg" >/dev/null 2>&1; then
        echo "    GRANTED : $pkg"; granted=$((granted+1))
      else
        echo "    no root : $pkg"
      fi
    done
    echo "    ---- $granted of $listed listed apps actually have root ----"
    if [ "$granted" = "0" ]; then
      echo "    *** NO app has a root profile. The manager is not persisting"
      echo "        grants to this driver at all -- a manager/driver pairing"
      echo "        problem, not something this module can fix. ***"
    fi
  fi
  echo ""
  echo "-- KERNEL VERDICT (dmesg) --"
  # The sucompat hook logs exactly where it stops. This is authoritative:
  #   "su found"                -> hook fired, redirect to /data/adb/ksud happened
  #   "chrooted environment"    -> current_chrooted() blocked it
  #   (nothing at all)          -> the hook is NOT being called for execve
  dm="$(dmesg 2>/dev/null | grep -iE "sucompat|su_compat|su found|su->sh" | tail -20)"
  if [ -n "$dm" ]; then
    echo "$dm" | sed 's/^/  /'
  else
    echo "  (no sucompat messages in dmesg)"
    echo "  If nothing appears after you run \`su\`, the execve hook is not firing"
    echo "  at all -- that points at the kernel hook wiring, not at permissions."
  fi
  echo ""
  echo "-- redirect target --"
  # our branch (CONFIG_KSU_SUSFS) rewrites /system/bin/su -> /data/adb/ksud
  if [ -e /data/adb/ksud ]; then
    echo "  /data/adb/ksud : present ($(stat -c '%A %U:%G' /data/adb/ksud 2>/dev/null))"
  else
    echo "  /data/adb/ksud : MISSING  <-- su redirects here; execve would fail ENOENT"
  fi
  echo "  /system/bin/sh : $([ -x /system/bin/sh ] && echo ok || echo MISSING)"
  echo ""
  echo "-- what to do --"
  echo "  If 'uid present in allowlist' is NO:"
  echo "    The package name is stored but with a STALE uid (Termux was"
  echo "    reinstalled, so Android gave it a new uid). The kernel authorises by"
  echo "    UID, so the old entry does nothing."
  echo "    Fix: SukiSU manager -> Superuser -> toggle Termux OFF, then ON."
  echo "    That rewrites the entry with the current uid. Then force-stop Termux"
  echo "    from recents and reopen it."
  echo "  If it is YES but su still fails, send a fresh diagnostic -- the dmesg"
  echo "  section will show whether execveat fired."
  echo "===== end ====="
}

cmd_diag() {
  echo "===== X1 Kernel Manager diagnostic ====="
  echo "module   : $(grep -E '^version=' "$MODDIR/module.prop" 2>/dev/null | cut -d= -f2)"
  echo "date     : $(date 2>/dev/null)"
  echo "kernel   : $(uname -r 2>/dev/null)"
  echo "device   : $(getprop ro.product.model 2>/dev/null) / $(getprop ro.product.device 2>/dev/null)"
  echo "ksud     : $(ksud_bin)"
  echo ""
  echo "----- raw 'ksud feature get' output (all features) -----"
  kb="$(ksud_bin)"
  if [ -n "$kb" ]; then
    for f in su_compat kernel_umount sulog adb_root selinux_hide webview_zygote_umount; do
      echo "--- $f ---"
      "$kb" feature get "$f" 2>&1
    done
  else
    echo "ksud not found"
  fi
  echo ""
  echo "----- feature list -----"
  [ -n "$kb" ] && "$kb" feature list 2>&1
  echo ""
  echo "----- our module feature claims -----"
  feature_claims_report
  echo ""
  echo "----- set attempt (dry, su_compat) -----"
  if [ -n "$kb" ]; then
    cur="$(feature_value su_compat)"
    echo "current value: ${cur:-unknown}"
    echo "attempting set to same value to surface any authorization error:"
    KSU_MODULE="${MODID:-ox_op13_kernel_manager}" "$kb" feature set su_compat "${cur:-1}" 2>&1
  fi
  echo ""
  echo "----- sucompat kernel messages (authoritative) -----"
  dmesg 2>/dev/null | grep -iE "sucompat|su_compat|su found|su->sh" | tail -25 || echo "  (none)"
  echo ""
  echo "----- su redirect target -----"
  echo "  /data/adb/ksud : $([ -e /data/adb/ksud ] && stat -c '%A %U:%G %s bytes' /data/adb/ksud 2>/dev/null || echo MISSING)"
  echo "  /system/bin/sh : $([ -x /system/bin/sh ] && echo ok || echo MISSING)"
  echo ""
  echo "----- KSU allowlist (gates su per-app) -----"
  allowlist_check
  tu2="$(stat -c %u /data/data/com.termux 2>/dev/null)"
  echo "  termux uid authorised : $(uid_in_allowlist "$tu2") (uid ${tu2:-?})"
  allowlist_uids
  echo ""
  echo "----- mount hiding (boot-completed) -----"
  cat "$STATE_DIR/mount-hide.txt" 2>/dev/null | sed 's/^/  /' || echo "  (never run)"
  echo "  live now:"; mount_hide_report 2>/dev/null
  echo "  susfs hiding state:"; susfs_hide_report 2>/dev/null
  echo "  susfs capabilities:"; susfs_capabilities 2>/dev/null
  echo ""
  echo "----- SUSFS -----"
  echo "state         : $(susfs_state)"
  echo "configurators : $(susfs_configurators)"
  echo ""
  echo "----- modules -----"
  ls -1d /data/adb/modules/*/ 2>/dev/null | sed 's|/data/adb/modules/||;s|/$||' | sed 's/^/  /'
  echo ""
  echo "----- our config -----"
  for k in selinux_hide su_compat kernel_umount ram_expand profile zram_enable; do
    printf "  %-14s %s\n" "$k" "$(cfg_get "$k" unset)"
  done
  echo ""
  echo "----- recent module log -----"
  tail -40 "$STATE_DIR/oxkm.log" 2>/dev/null || echo "  (no log)"
  echo "===== end ====="
}

cmd_hardening() {
  ui_sec "Hardening" "every hiding-related switch in one place"
  ui_row "Root driver" "$(root_impl_name)"
  if feature_writes_allowed; then ui_row "Feature switches" "allowed (only when you flip one)" ok
  else ui_row "Feature switches" "locked on $(root_impl_name)" info; fi
  ss="$(susfs_state)"; ui_row "SUSFS" "$ss" "$(case "$ss" in active*) echo ok;; *) echo bad;; esac)"
  se="$(getenforce 2>/dev/null || echo unknown)"; ui_row "SELinux" "$se" "$(tone_onoff "$se" bad)"
  ui_sec "Kernel features" "as reported by ksud"
  for f in selinux_hide kernel_umount webview_zygote_umount su_compat adb_root sulog; do
    v="$(feature_value "$f")"
    case "$v" in 1) ui_row "$f" "on" ok;; 0) ui_row "$f" "off";; *) ui_row "$f" "${v:-unknown}";; esac
  done
  ui_sec "Who manages what"
  for f in su_compat kernel_umount selinux_hide; do
    v="$(ksud module config get "manage.$f" 2>/dev/null)"
    ui_row "manage.$f" "${v:-not claimed}"
  done
  ui_chips "SUSFS configurators" "$(susfs_configurators)"
  if w="$(susfs_conflict_warning)"; then ui_note "$w" bad; fi
  return 0
}

# v0.8.0: attestation / TEE readout.
# IMPORTANT AND DELIBERATE: this is REPORT-ONLY. Hardware-backed attestation
# (Soter, Play Integrity STRONG, keystore attestation) is evaluated inside the
# TEE / secure world. The TEE learns the verified-boot state from the boot chain
# and hardware fuses -- it does not consult Android userspace. No root module can
# make the TEE mint valid attestation keys on an unlocked bootloader.
# A Soter line such as
#   keyPrep ask=false, askModel=false, auth=false, finalErr=4, signing=skipped
# means TEE-side key provisioning failed, which is expected with an unlocked
# bootloader. We surface the facts instead of pretending to fix them.
cmd_attest() {
  vbs="$(getprop ro.boot.verifiedbootstate 2>/dev/null)"
  vbm="$(getprop ro.boot.vbmeta.device_state 2>/dev/null)"
  flash="$(getprop ro.boot.flash.locked 2>/dev/null)"
  ui_sec "Attestation / TEE" "report only"
  ui_row "Verified boot" "${vbs:-unknown}" "$(case "$vbs" in green) echo ok;; *) echo warn;; esac)"
  ui_row "vbmeta state" "${vbm:-unknown}" "$(case "$vbm" in locked) echo ok;; *) echo warn;; esac)"
  ui_row "flash.locked" "${flash:-unknown}"
  ui_row "SOTER" "$([ -n "$(getprop ro.soter.version 2>/dev/null)" ] && getprop ro.soter.version || echo 'not reported')"
  case "$vbs" in
    green) ui_note "Properties present as locked. Whether hardware attestation passes is decided by the TEE and your keybox, not by these properties." info ;;
    orange|yellow|red) ui_note "Bootloader unlocked ($vbs). TEE-backed attestation (SOTER keys, Play Integrity STRONG) is decided in the secure world; no kernel or module can change it." warn ;;
    *) ui_note "Verified boot state unreadable." warn ;;
  esac
}

cmd_apply() {
  prof="$(cfg_get profile "$PROFILE_DEFAULT")"
  cmode="$(cfg_get charge_mode "normal")"
  log "APPLY: profile=$prof zram_alg=$(cfg_get zram_alg "$ZRAM_DEFAULT") zram_size=$(cfg_get zram_size "auto") charge=$cmode tcp=$(cfg_get tcp_cc "auto")"
  wait_boot_completed || true
  apply_profile "$prof" || true
  apply_zram_mode_early "$(zram_effective_alg)" || true
  ram_expand_apply || true
  # v0.8.0: optionally turn on SELinux policy hiding at boot. Off by default in
  # the driver (ksu_selinux_hide_running = false), so it must be asserted each
  # boot if the user wants it. Controlled by the selinux_hide config key.
  # v1.5.0: claim our features with ksud first, so the feature_set calls below
  # are authorized instead of being rejected as "managed by module(s)".
  # v2.3.0: undo any claims a previous version wrote, then leave features alone.
  # v2.4.0: earlier versions STORED selinux_hide/su_compat/kernel_umount = 1, and
  # cfg_get returns those stored values, so the "leave the driver alone" default
  # never took effect on an upgraded install. Forcing kernel_umount=1 marks apps
  # and shells "umounted", and on the old-generation SUSFS the fs/exec.c guard
  # then skips the su redirect for them -- which is how this module broke `su`.
  # Clear the carried-over values ONCE, then never touch features unless asked.
  if [ ! -f "$STATE_DIR/.features_reset_v240" ]; then
    for _k in selinux_hide su_compat kernel_umount; do
      cfg_set "$_k" "unset" >/dev/null 2>&1 || true
    done
    : > "$STATE_DIR/.features_reset_v240" 2>/dev/null || true
    log "FEATURE: cleared carried-over feature keys (v2.4.0 one-time reset)"
  fi
  # v2.7.0: mount registration moved to boot-completed.sh. Running it here
  # (service.sh) was too early -- module overlays are not mounted yet, so
  # /proc/1/mountinfo shows nothing and the registration was a no-op.
  feature_unclaim
  # v2.3.0: default is "unset" = do not touch the driver's own state.
  case "$(cfg_get selinux_hide unset)" in
    1|true|True|on|On|yes|Yes) feature_set selinux_hide 1 >/dev/null 2>&1 || true ;;
    0|false|False|off|Off|no|No) feature_set selinux_hide 0 >/dev/null 2>&1 || true ;;
  esac
  # v1.3.0: su_compat controls whether the kernel answers /system/bin/su. Driver
  # default is ON (ksu_su_compat_enabled = true), but a second SUSFS configurator
  # hiding the path, or a manual toggle, can turn it off -> `su` "not found" in
  # Termux even though root is granted. Only act when the key is explicitly set,
  # so we never override the driver's own default.
  case "$(cfg_get su_compat unset)" in
    1|true|True|on|On|yes|Yes) feature_set su_compat 1 >/dev/null 2>&1 || true ;;
    0|false|False|off|Off|no|No) feature_set su_compat 0 >/dev/null 2>&1 || true ;;
  esac
  # v1.3.0: kernel_umount removes root-managed mounts from unprivileged app
  # namespaces (the "visible process mount table contains a root-managed mount
  # token" finding). Driver default ON; assert on explicit user request.
  case "$(cfg_get kernel_umount unset)" in
    1|true|True|on|On|yes|Yes) feature_set kernel_umount 1 >/dev/null 2>&1 || true ;;
    0|false|False|off|Off|no|No) feature_set kernel_umount 0 >/dev/null 2>&1 || true ;;
  esac
  charge_apply_mode "$cmode" >/dev/null 2>&1 || true
  update_override_desc
  # v2.14.0: at boot nobody reads status.txt (the WebUI builds status live), and
  # building it scans every module and the kernel config -- skip it there.
  [ "${OX_BOOT:-0}" = "1" ] || status_text > "$STATE_DIR/status.txt" 2>/dev/null || true
}

cmd_zram_early() { apply_zram_mode_early "$(zram_effective_alg)" || true; }
cmd_zram_apply() { apply_zram_mode_early "$(zram_effective_alg)"; update_override_desc; status_text > "$STATE_DIR/status.txt" 2>/dev/null || true; }

cmd_live() {
  bt="$(batt_temp_c)"; cap="$(batt_int capacity)"; st="$(batt_status)"; ma="$(batt_current_ma)"
  ui_sec "Battery now"
  ui_tile "Level" "${cap}%" "$st" "$( [ "$cap" -le 15 ] 2>/dev/null && echo bad)"
  ui_tile "Temperature" "${bt}°C" "battery" "$(tone_temp "$bt" 40 45)"
  ui_tile "Current" "${ma#-} mA" "$(case "$st" in Charging) echo charging;; Full) echo full;; *) echo drawing;; esac)"
  _pw="$(batt_power_w)"; ui_tile "Power" "${_pw#-} W" "$(batt_voltage_v) V"
  ui_sec "Performance"
  ui_row "Profile" "$(cfg_get profile "$PROFILE_DEFAULT")"
  ui_row "TCP" "$(det_bbr_current)"
  ui_row "I/O" "$(det_iosched_runtime)"
  if zram_swapon; then ui_row "ZRAM" "$(zram_cur_algo 2>/dev/null) · $(fmt_bytes_gb "$(zram_disksize)")" ok
  else ui_row "ZRAM" "swap inactive" bad; fi
  re="$(ram_expand_state)"; ui_row "RAM Expansion" "$re" "$(case "$re" in on*) echo ok;; pending*) echo warn;; esac)"
  ui_sec "Thermals" "hottest sensors first"
  thermal_dump 7
}
cmd_set() {
  key="$1"; val="$2"
  case "$key" in
    profile)
      case "$val" in battery|balanced|performance|gaming|stock|stocklike) ;; *) echo "Invalid profile"; exit 2;; esac
      val="$(profile_norm "$val")"
      ;;
    zram_mode)
      case "$val" in system|lz4) ;; *) echo "Invalid zram_mode"; exit 2;; esac
      ;;
    mount_hide)
      case "$val" in 0|1|true|false|on|off|yes|no) ;; *) echo "Invalid mount_hide (0/1)"; exit 2;; esac
      ;;
    selinux_hide)
      case "$val" in 0|1|true|false|on|off|yes|no) ;; *) echo "Invalid selinux_hide (0/1)"; exit 2;; esac
      ;;
    su_compat|kernel_umount)
      case "$val" in 0|1|true|false|on|off|yes|no) ;; *) echo "Invalid $key (0/1)"; exit 2;; esac
      ;;
    zram_alg)
      case "$val" in system|lz4|zstd|lzo|lzo-rle|lz4k|lz4hc|lz4kd|842|zstdn|zstd_o) ;; *) echo "Invalid zram_alg"; exit 2;; esac
      # v0.7.0: the name may be spelled correctly yet not exist in THIS kernel
      # (e.g. lz4kd/lz4k/842 need optional source patches we do not apply).
      # Warn loudly rather than accept a setting that will silently do nothing.
      if ! zram_alg_supported "$val"; then
        echo "WARNING: '$val' is not supported by this kernel."
        echo "Supported here: $(zram_supported_algs)"
        echo "Setting saved, but ZRAM will keep using its current algorithm."
      fi
      ;;
    zram_size)
      case "$val" in orig|keep|current|auto) ;; *) echo "$val" | grep -qE '^[0-9]+$' || { echo "Invalid zram_size"; exit 2; } ;; esac
      ;;
    zram_force|profile_zram_link)
      case "$val" in 0|1|true|false|On|Off|on|off) ;; *) echo "Invalid boolean"; exit 2;; esac
      case "$val" in true|On|on) val=1 ;; false|Off|off) val=0 ;; esac
      ;;
    tcp_cc)
      case "$val" in auto|bbr|cubic|reno|westwood|bic|dctcp) ;; *) echo "Invalid tcp_cc"; exit 2;; esac
      ;;
    charge_mode)
      case "$val" in normal|pause|bypass) ;; *) echo "Invalid charge_mode"; exit 2;; esac
      ;;
    zram_enable|ram_expand)
      case "$val" in 0|1|true|false|On|Off|on|off) ;; *) echo "Invalid boolean"; exit 2;; esac
      case "$val" in true|On|on) val=1 ;; false|Off|off) val=0 ;; esac
      ;;
    theme|live_interval)
      ;;
    *) echo "Unknown key"; exit 2;;
  esac
  cfg_set "$key" "$val"
  echo "OK"
}

cmd_cycle() {
  cur="$(profile_norm "$(cfg_get profile "$PROFILE_DEFAULT")")"
  case "$cur" in balanced) nxt="performance" ;; performance) nxt="battery" ;; battery) nxt="balanced" ;; *) nxt="balanced" ;; esac
  cfg_set profile "$nxt"
  log "CYCLE: $cur -> $nxt"
  cmd_apply
  echo "Profile switched: $cur -> $nxt"
}

cmd_boost() {
  mins="${1:-15}"
  old="$(cfg_get profile "$PROFILE_DEFAULT")"
  cfg_set profile performance
  cmd_apply
  echo "Performance boost applied. Profile changed from: $old"
  echo "Tip: switch back manually or use: sh $0 set profile balanced && sh $0 apply"
}


# v2.14.0: the WebUI used to make ~35 separate su calls on open (one per setting,
# each starting ksud). This prints every value it needs in one pass, as
# key=value lines, read straight from ksud's config list when available.
cmd_ui_init() {
  _all="$(ksud module config list 2>/dev/null)"
  for k in profile zram_alg zram_size zram_force profile_zram_link tcp_cc theme \
           charge_mode live_interval zram_enable ram_expand mount_hide selinux_hide \
           privacy_enable privacy_uname_spoof privacy_susmap privacy_avc_spoof \
           privacy_cmdline_spoof privacy_prio_filter privacy_prio_apps privacy_path_allow \
           privacy_uname_release privacy_uname_version privacy_hide_rootdata integ_coop integ_sync_trickystore \
           soter_boot_fix dexopt_auto; do
    v="$(printf '%s\n' "$_all" | sed -n "s/^${k}[[:space:]]*[=:][[:space:]]*//p" | head -1)"
    # fall back to the file store only (cfg_get would start ksud again per key)
    [ -z "$v" ] && v="$(grep -m1 "^${k}=" "$CFG_FILE" 2>/dev/null | sed 's/^[^=]*=//')"
    echo "cfg.$k=$v"
  done
  echo "feature_writes=$(feature_writes_allowed && echo 1 || echo 0)"
  echo "dev_mode=$(dev_on && echo 1 || echo 0)"
  echo "root_name=$(root_impl_name)"
  for f in su_compat kernel_umount selinux_hide; do echo "feat.$f=$(feature_value "$f")"; done
  echo "zram_algs=$(zram_supported_algs)"
  echo "vb=$(getprop ro.boot.vbmeta.device_state 2>/dev/null)/$(getprop ro.boot.verifiedbootstate 2>/dev/null)"
  echo "version=$(sed -n 's/^version=//p' "$MODDIR/module.prop" 2>/dev/null)"
  dexopt_status | sed 's/^/dex./'
}

case "${1-}" in
  apply) cmd_apply ;;
  status) status_text ;;
  live) cmd_live ;;
  set) cmd_set "${2-}" "${3-}" ;;
  cycle) cmd_cycle ;;
  boost) cmd_boost "${2-15}" ;;
  zram-early) cmd_zram_early ;;
  zram-apply) cmd_zram_apply ;;
  zram-algs) zram_supported_algs ;;
  susfs) susfs_state ;;
  root-impl) root_impl ;;
  mount-hide) susfs_hide_mounts_apply; mount_hide_apply ;;
  susfs-hide) susfs_hide_mounts_apply ;;
  susfs-config) susfs_hide_report ;;
  susfs-caps) susfs_capabilities ;;
  mount-list) mount_hide_report ;;
  feature-writes-allowed) feature_writes_allowed && echo 1 || echo 0 ;;
  # v0.8.0 kernel-feature control (via ksud's supported CLI)
  feature-list) feature_list ;;
  feature-get) feature_get "${2:-selinux_hide}" ;;
  feature-value) feature_value "${2:-selinux_hide}" ;;
  feature-set) feature_set "${2:-}" "${3:-}" ;;
  selinux-hide-on) feature_set selinux_hide 1 ;;
  selinux-hide-off) feature_set selinux_hide 0 ;;
  su-compat-on) cfg_set su_compat 1; feature_set su_compat 1 ;;
  su-compat-off) cfg_set su_compat 0; feature_set su_compat 0 ;;
  umount-on) cfg_set kernel_umount 1; feature_set kernel_umount 1 ;;
  umount-off) cfg_set kernel_umount 0; feature_set kernel_umount 0 ;;
  susfs-configurators) susfs_configurators ;;
  gms-refresh) gms_refresh ;;
  hardening) cmd_hardening ;;
  diag) cmd_diag ;;
  sucheck) cmd_sucheck ;;
  allowlist) allowlist_check ;;
  diag-save) cmd_diag > "$STATE_DIR/diagnostic.txt" 2>&1; echo "saved: $STATE_DIR/diagnostic.txt"; ;;
  feature-unclaim) feature_unclaim; echo "unclaimed"; feature_claims_report ;;
  device) cmd_deviceinfo ;;
  # v2.19.0
  health) health_check ;;
  stamp) stamp_read ;;
  vendor-symbols) vendor_symbols_save ;;
  dev-on) dev_enable; dev_status ;;
  dev-off) dev_disable; dev_status ;;
  dev-scan) if dev_on; then dev_scan; fi ;;
  dev-run) dev_run ;;
  dev-status) dev_status ;;
  dev-export) dev_export ;;
  dev-clear) dev_clear ;;
  attest) cmd_attest ;;
  zram-on) cfg_set zram_enable 1; cmd_zram_apply ;;
  zram-off) cfg_set zram_enable 0; cmd_zram_apply ;;
  ram-expand) ram_expand_apply ;;
  # v2.10.0 privacy engine
  privacy-apply) privacy_apply_all ;;
  privacy-status) privacy_status ;;
  privacy-on) cfg_set privacy_enable 1; privacy_apply_all ;;
  privacy-off)
    cfg_set privacy_enable 0
    sb="$(susfs_tool 2>/dev/null)"
    [ -n "$sb" ] && "$sb" set_uname 'default' 'default' >/dev/null 2>&1 || true
    echo "Privacy engine disabled. uname restored; reboot to fully clear path/mount hiding."
    ;;
  privacy-set) cfg_set "${2:-}" "${3:-}"; echo "set ${2:-}=${3:-}; run privacy-apply to re-apply." ;;
  privacy-add-path) privacy_add_path "${2:-}" ;;
  privacy-remove-path) privacy_remove_path "${2:-}" ;;
  # v2.14.0 app optimisation (speed-profile)
  dexopt-start) dexopt_start manual ;;
  dexopt-run) dexopt_run "${2:-manual}" ;;
  dexopt-cancel) dexopt_cancel ;;
  dexopt-status) dexopt_status ;;
  dexopt-dismiss) dexopt_dismiss ;;
  dexopt-log) dexopt_log "${2:-40}" ;;
  # v2.14.0: one call that returns everything the WebUI needs on open
  ui-init) cmd_ui_init ;;
  privacy-list) privacy_list_paths ;;
  # v2.11.0 integrity-stack integration
  preflight) preflight_check ;;
  soter-fix) soter_fix_now ;;
  soter-run) soter_run ;;
  soter-status) soter_status ;;
  soter-boot-on) cfg_set soter_boot_fix 1; echo "SOTER boot loop enabled (runs at every boot)." ;;
  soter-boot-off) cfg_set soter_boot_fix 0; echo "SOTER boot loop disabled." ;;
  soter-set-service) cfg_set soter_service "${2:-}"; echo "SOTER service override set to: ${2:-}" ;;
  integ-status) integ_dashboard ;;
  integ-apply) integ_apply_all ;;
  integ-harden) integ_harden_all ;;
  integ-sync-ts) integ_sync_trickystore ;;
  integ-conflicts) integ_conflict_report ;;
  integ-targets) integ_targets ;;
  integ-add-target) integ_add_target "${2:-}" ;;
  integ-remove-target) integ_remove_target "${2:-}" ;;
  gms-recheck) gms_refresh ;;
  *) echo "Usage: oxkm.sh {apply|status|live|health|vendor-symbols|set <key> <value>|cycle|boost [minutes]|zram-early|zram-apply|zram-on|zram-off|ram-expand|privacy-apply|privacy-status|privacy-on|privacy-off|privacy-set <key> <val>|privacy-add-path <path>|privacy-remove-path <path>|privacy-list|dexopt-start|dexopt-status|dexopt-cancel|dexopt-dismiss|dexopt-log|preflight|soter-fix|soter-status|soter-boot-on|soter-boot-off|integ-status|integ-harden|integ-apply|integ-sync-ts|integ-conflicts|integ-targets|integ-add-target <pkg>|integ-remove-target <pkg>}" ;;
esac
