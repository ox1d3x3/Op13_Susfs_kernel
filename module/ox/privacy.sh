#!/system/bin/sh
# X1 Kernel Manager - SUSFS privacy engine
# v2.10.0, extended in v2.14.0 for SUSFS v2.4.0 (UID filters, /data/media
# underlying paths, Nova/BakaSU manager traces, accurate counters).
#
# This file is sourced by ox/common.sh. It drives the ksu_susfs userspace tool
# (bundled in the module at ox/bin/ksu_susfs) to hide root traces from apps that
# scan the filesystem, process maps, uname and kernel cmdline.
#
# Scope: files, mounts, process maps, uname and the kernel AVC log, for app
# processes the root manager has marked umounted (every non-root app by default).
# Attestation is left to your TrickyStore / keybox / Play Integrity Fix setup.
#
# All commands are gated so a missing binary or unsupported kernel degrades to a
# clear message instead of a crash. Every mutating call is logged.

# ---- binary discovery -------------------------------------------------------
# Prefer the copy we bundle in the module, then the paths sidex15's / CCTV18's
# susfs4ksu module would install to.
susfs_tool() {
  # v2.11.1: one source of truth. susfs_bin (common.sh) checks the bundled
  # ox/bin/ksu_susfs first, so the privacy engine and mount hiding can no longer
  # disagree about whether the tool exists.
  susfs_bin
}


# ---- privacy config defaults ------------------------------------------------
# Config keys (stored in $STATE_DIR via cfg_get/cfg_set):
#   privacy_enable        1  master switch for the whole engine
#   privacy_susmap        1  hide zygisk/module .so from /proc/self/maps
#   privacy_avc_spoof     1  spoof 'su' tcontext in the kernel AVC log
#   privacy_uname_spoof   1  apply privacy_uname_release/version if you set them (no fake defaults)
#   privacy_cmdline_spoof 0  spoof /proc/bootconfig (off by default: normal apps cannot read it)
#   privacy_hide_mounts   1  hide sus mounts from non-su processes
#   privacy_prio_filter   1  v2.14.0: hide root-tool app UIDs from getpriority /
#                            setpriority / ioprio probing (SUSFS v2.4.0)
#   privacy_prio_apps     "" extra packages for the priority filter (comma list)
#   privacy_path_allow    "" v2.14.0: apps allowed to SEE hidden paths (comma
#                            list; empty = hidden from every app, the default)
#   privacy_hide_rootdata 1  v2.18.0: hide installed root tools' private data
#                            folders from other apps (they are auto-allowed)
# uname spoof stays ON per your choice, but only applies real strings you provide.

priv_cfg() { cfg_get "$1" "$2"; }
priv_on()  { case "$(priv_cfg "$1" "$2")" in 1|true|True|on|On|yes|Yes) return 0;; *) return 1;; esac; }

# ---- default hide list ------------------------------------------------------
# Read-only paths that commonly betray root. add_sus_path hides a path and its
# subtree from umounted app processes (uid >= 10000). These are safe: they are
# root-manager and recovery artifacts, never legitimate app dependencies.
priv_default_paths() {
  cat <<'EOF'
/data/adb/ksu
/data/adb/ksud
/data/adb/modules
/data/adb/modules_update
/data/adb/service.d
/data/adb/post-fs-data.d
/data/adb/sepolicy.rule
/system/addon.d
/system/bin/install-recovery.sh
/vendor/bin/install-recovery.sh
EOF
}

# Frequently-recreated paths in /sdcard use add_sus_path_loop so they are re-hidden
# each time a marked app is spawned by zygote.
# v2.14.0: every /sdcard entry is also added at its underlying /data/media/0
# path. SUSFS upstream: without that, a hidden /sdcard path can still be found
# through the lower filesystem (the "zwc" trick). SukiSU Nova and APatch manager
# folders added. Only root-manager folders are listed: SUSFS hides a path from
# every app, including the app that owns it.
priv_default_sdcard_rel() {
  cat <<'EOF2'
TWRP
Fox
Android/data/com.topjohnwu.magisk
Android/data/io.github.vvb2060.magisk
Android/data/io.github.huskydg.magisk
Android/data/me.weishu.kernelsu
Android/data/com.rifsxd.ksunext
Android/data/com.sukisu.ultra
Android/data/com.sukisu.nova
Android/data/com.resukisu.resukisu
Android/data/me.bmax.apatch
EOF2
}
priv_default_loop_paths() {
  for _r in $(priv_default_sdcard_rel); do
    echo "/sdcard/$_r"
    echo "/data/media/0/$_r"
  done
  echo /data/local/tmp/main.jar
}

# v2.14.0: root tools whose app UIDs the priority filter hides. Only the ones
# actually installed are sent to the kernel. Detectors call getpriority(PRIO_USER,
# uid) on every UID to find running root apps; SUSFS v2.4.0 makes those UIDs
# look unused to any app (uid >= 10000). System services are never affected,
# and an app can still query itself.
PRIV_ROOT_APPS="com.resukisu.resukisu com.sukisu.nova com.sukisu.ultra me.weishu.kernelsu com.rifsxd.ksunext com.topjohnwu.magisk io.github.huskydg.magisk io.github.vvb2060.magisk me.bmax.apatch org.lsposed.manager com.tsng.hidemyapplist org.frknkrc44.hma_oss io.github.a13e300.ksuwebui com.termux bin.mt.plus bin.mt.plus.canary moe.shizuku.privileged.api io.github.muntashirakon.AppManager io.github.vvb2060.keyattestation"

# installed package names, one per line (cheap: no pm spawn when readable)
priv_installed_pkgs() {
  if [ -r /data/system/packages.list ]; then
    cut -d' ' -f1 /data/system/packages.list 2>/dev/null
  else
    pm list packages 2>/dev/null | sed 's/^package://'
  fi
}

# Keep only valid, installed package names; output comma-separated, de-duplicated.
priv_pkg_csv() {
  _inst="$(priv_installed_pkgs)"
  _out=""
  for _p in $(echo "$*" | tr ',' ' '); do
    case "$_p" in *[!A-Za-z0-9._]*|"") continue ;; esac
    printf '%s\n' "$_inst" | grep -qx "$_p" || continue
    case ",$_out," in *",$_p,"*) continue ;; esac
    _out="${_out:+$_out,}$_p"
  done
  echo "$_out"
}

# User-added paths live in this file, one per line.
PRIV_USER_PATHS="${STATE_DIR:-/data/adb/ox_kernel_manager}/privacy_paths.txt"

# ---- uname stock string -----------------------------------------------------
# Default spoof target: the OP13 stock-mimic release the kernel already reports,
# with a plausible stock build-version banner. Overridable via config keys
# privacy_uname_release / privacy_uname_version.
# v2.11.1: no built-in fake values. The kernel already reports the stock-mimic
# release (kernel_suffix, set at build time), and the previous default version
# string used the CURRENT time at every boot -- a kernel whose "build date"
# changes on each boot is itself an anomaly. Spoofing now happens only when you
# supply real strings copied from a stock OnePlus 13 `uname -r` / `uname -v`.
# The cleaner alternative is the workflow's BUILD_TIME input set to the stock
# timestamp, which needs no runtime spoof at all.

# ---- individual operations --------------------------------------------------

# v2.11.1: hide ONLY loop devices whose backing file is a root-module image under
# /data/adb. Android itself mounts APEX packages through loop devices, so blindly
# hiding loop0-7 (as v2.10/2.11 did) removed ordinary system devices and left
# visible gaps in the numbering -- a new anomaly rather than a fix.
priv_module_loops() {
  for d in /sys/block/loop*; do
    [ -r "$d/loop/backing_file" ] || continue
    case "$(cat "$d/loop/backing_file" 2>/dev/null)" in
      /data/adb/*) echo "$d"; echo "/sys/devices/virtual/block/${d##*/}"; echo "/proc/fs/ext4/${d##*/}"; echo "/proc/fs/jbd2/${d##*/}-8" ;;
    esac
  done
}

# SUSFS redirects hidden paths to a name that "does not exist" (..5.u.S). An app
# with all-files access can create it, so upstream clears these leftovers each
# boot. Only those exact names are removed.
priv_clean_leftovers() {
  for _d in /sdcard /sdcard/Android/data /sdcard/Android/media /sdcard/Android/obb; do
    [ -e "$_d/..5.u.S" ] && rm -rf "$_d/..5.u.S" 2>/dev/null
  done
  return 0
}

priv_apply_paths() {
  sb="$(susfs_tool)"; [ -z "$sb" ] && { echo "  ksu_susfs not found; cannot hide paths."; return 1; }
  # v2.14.0: plain for-loops (paths never contain spaces) so the counters are
  # real. The old "cmd | while" loops ran in a subshell and always reported 0.
  n=0; f=0; l=0; u=0
  priv_clean_leftovers
  for p in $(priv_default_paths); do
    [ -e "$p" ] || continue
    if "$sb" add_sus_path "$p" >/dev/null 2>&1; then n=$((n+1)); else f=$((f+1)); fi
  done
  # module-image loop devices only (see priv_module_loops)
  for p in $(priv_module_loops); do
    [ -e "$p" ] || continue
    if "$sb" add_sus_path "$p" >/dev/null 2>&1; then n=$((n+1)); else f=$((f+1)); fi
  done
  # v2.18.0: hiding /proc/fs/jbd2/loopN-8 leaves the directory's link count
  # one too high per hidden journal, which gives the hidden entry away. Spoof
  # it down by the number hidden (SUSFS upstream recipe), never below 2.
  _jh=0
  for p in $(priv_module_loops); do case "$p" in /proc/fs/jbd2/*) [ -e "$p" ] && _jh=$((_jh+1)) ;; esac; done
  if [ "$_jh" -gt 0 ] && [ -d /proc/fs/jbd2 ]; then
    _nl="$(stat -c %h /proc/fs/jbd2 2>/dev/null)"
    if [ -n "$_nl" ]; then
      _nl=$((_nl - _jh)); [ "$_nl" -lt 2 ] && _nl=2
      "$sb" add_sus_kstat_statically /proc/fs/jbd2 default default "$_nl" default default default default default default default default default >/dev/null 2>&1 \
        && log "PRIVACY: /proc/fs/jbd2 nlink spoofed to $_nl"
    fi
  fi
  # loop (frequently recreated) paths -- no existence check, matches upstream advice
  for p in $(priv_default_loop_paths); do
    if "$sb" add_sus_path_loop "$p" >/dev/null 2>&1; then l=$((l+1)); else f=$((f+1)); fi
  done
  # user paths (one per line; may contain spaces, so read line by line from a file)
  if [ -f "$PRIV_USER_PATHS" ]; then
    while IFS= read -r p; do
      [ -z "$p" ] && continue
      case "$p" in \#*) continue;; esac
      if "$sb" add_sus_path "$p" >/dev/null 2>&1 || "$sb" add_sus_path_loop "$p" >/dev/null 2>&1; then
        u=$((u+1))
        case "$p" in /sdcard/*) "$sb" add_sus_path_loop "/data/media/0/${p#/sdcard/}" >/dev/null 2>&1 ;; esac
      else f=$((f+1)); fi
    done < "$PRIV_USER_PATHS"
  fi
  log "PRIVACY: sus_path static=$n loop=$l user=$u failed=$f"
  _rej=""; [ "$f" = "0" ] || _rej=" ($f rejected)"
  ui_row "Hidden paths" "$n fixed + $l re-hidden + $u of yours$_rej" "$( [ "$f" = 0 ] && echo ok || echo warn)"
  [ "$f" = "0" ] || ui_note "Rejected entries usually mean SUS_PATH is not built into this kernel." warn
  return 0
}

# v2.14.0: SUSFS v2.4.0 priority-UID filter.
priv_apply_prio_filter() {
  priv_on privacy_prio_filter 1 || { ui_row "Priority probes" "disabled by config"; return 0; }
  sb="$(susfs_tool)"; [ -z "$sb" ] && { ui_row "Priority probes" "ksu_susfs not found" bad; return 1; }
  csv="$(priv_pkg_csv "$PRIV_ROOT_APPS $(cfg_get privacy_prio_apps "")")"
  if [ -z "$csv" ]; then ui_row "Priority probes" "no root tools installed, nothing to hide"; return 0; fi
  if "$sb" set_priority_uid_filter "$csv" >/dev/null 2>&1; then
    _c="$(echo "$csv" | tr ',' '\n' | grep -c .)"
    log "PRIVACY: priority_uid_filter $csv"
    ui_row "Priority probes" "$_c root-tool app UID(s) hidden from priority probes" ok
  else
    ui_row "Priority probes" "not supported by this kernel (needs SUSFS v2.4.0)" bad
  fi
  return 0
}

# v2.14.0: SUSFS v2.4.0 sus_path UID filter. Opt-in only: when set, ONLY the
# listed apps can see hidden paths (handy for a file manager or Termux without
# su). Empty = hidden from every app, which is what you want for privacy.
priv_apply_path_allow() {
  PRIV_FILTER_OK=0
  sb="$(susfs_tool)"; [ -z "$sb" ] && return 1
  raw="$(cfg_get privacy_path_allow "")"
  # v2.18.0: when root apps' private data folders are hidden, those same apps
  # must be on the allow-list, or they could not open their own data.
  if priv_on privacy_hide_rootdata 1; then
    raw="$raw $PRIV_ROOT_APPS $(cfg_get privacy_prio_apps "")"
  fi
  csv="$(priv_pkg_csv "$raw")"
  [ -z "$csv" ] && { ui_row "Path allow-list" "none (hidden paths invisible to every app)" ok; return 0; }
  if "$sb" set_sus_path_uid_filter "$csv" >/dev/null 2>&1; then
    PRIV_FILTER_OK=1
    log "PRIVACY: sus_path_uid_filter $csv"
    ui_row "Path allow-list" "$(echo "$csv" | tr ',' '\n' | grep -c .) app(s) may see hidden paths" ok
  else
    ui_row "Path allow-list" "not supported by this kernel (needs SUSFS v2.4.0)" bad
  fi
  return 0
}

# v2.18.0: private data folders of installed root tools (/data/user/0/<pkg>,
# /data/user_de/0/<pkg>). Detectors probe these: a folder that exists but is
# "permission denied" proves the app is installed even when package visibility
# hides it. SUSFS makes them "not found" for every other app. Only done when
# the allow-list above was accepted, so the root apps keep their own data.
priv_root_data_paths() {
  for _p in $(priv_pkg_csv "$PRIV_ROOT_APPS $(cfg_get privacy_prio_apps "")" | tr ',' ' '); do
    for _b in /data/user/0 /data/user_de/0; do
      [ -d "$_b/$_p" ] && echo "$_b/$_p"
    done
  done
}
priv_apply_rootdata() {
  priv_on privacy_hide_rootdata 1 || { ui_row "Root app data folders" "disabled by config"; return 0; }
  sb="$(susfs_tool)"; [ -z "$sb" ] && return 1
  if [ "${PRIV_FILTER_OK:-0}" != "1" ]; then
    ui_row "Root app data folders" "skipped: allow-list not accepted by the kernel" warn
    return 0
  fi
  c=0; f=0
  for p in $(priv_root_data_paths); do
    if "$sb" add_sus_path "$p" >/dev/null 2>&1; then c=$((c+1)); else f=$((f+1)); fi
  done
  log "PRIVACY: root data folders hidden=$c failed=$f"
  ui_row "Root app data folders" "$c hidden from other apps$( [ "$f" = 0 ] || echo " ($f rejected)")" "$( [ "$f" = 0 ] && echo ok || echo warn)"
  return 0
}

# Hide the running root manager's own zygisk/module .so files from /proc/self/maps.
priv_apply_susmap() {
  priv_on privacy_susmap 1 || { ui_row "Module maps" "disabled by config"; return 0; }
  sb="$(susfs_tool)"; [ -z "$sb" ] && { echo "  ksu_susfs not found; cannot hide maps."; return 1; }
  c=0
  # v2.18.0: every native library a module can inject (zygisk modules of all
  # ABIs, and loaders such as ZygiskNext / ReZygisk / LSPosed in lib/ lib64/).
  # (module-replaced system libraries are left alone: those are mapped under
  # their /system path and apps may legitimately look them up.)
  for so in /data/adb/modules/*/zygisk/*.so /data/adb/modules/*/lib/*.so /data/adb/modules/*/lib64/*.so; do
    [ -f "$so" ] || continue
    "$sb" add_sus_map "$so" >/dev/null 2>&1 && c=$((c+1))
  done
  log "PRIVACY: sus_map hid $c mapped object(s)"
  ui_row "Module maps" "hid $c mapped module object(s) from /proc maps" ok
  return 0
}

priv_apply_avc_spoof() {
  priv_on privacy_avc_spoof 1 || { ui_row "su in kernel log" "disabled by config"; return 0; }
  sb="$(susfs_tool)"; [ -z "$sb" ] && { echo "  ksu_susfs not found; cannot spoof avc log."; return 1; }
  if "$sb" enable_avc_log_spoofing 1 >/dev/null 2>&1; then
    log "PRIVACY: avc_log_spoofing=1"
    ui_row "su in kernel log" "enabled (su tcontext masked in kernel AVC log)" ok
  else
    ui_row "su in kernel log" "not supported by this kernel" bad
  fi
  return 0
}

priv_apply_uname() {
  sb="$(susfs_tool)"; [ -z "$sb" ] && { ui_row "uname" "ksu_susfs not found" bad; return 1; }
  rel="$(cfg_get privacy_uname_release "")"
  ver="$(cfg_get privacy_uname_version "")"
  if ! priv_on privacy_uname_spoof 1 || [ -z "$rel$ver" ]; then
    "$sb" set_uname 'default' 'default' >/dev/null 2>&1 || true
    if priv_on privacy_uname_spoof 1; then
      ui_row "uname" "real kernel strings kept (no stock strings configured; release is already stock-mimic)"
    else
      ui_row "uname" "spoof off"
    fi
    return 0
  fi
  if "$sb" set_uname "${rel:-default}" "${ver:-default}" >/dev/null 2>&1; then
    log "PRIVACY: uname spoofed release=${rel:-default}"
    ui_row "uname" "spoofed to your configured stock strings" ok
  else
    ui_row "uname" "kernel rejected set_uname (SPOOF_UNAME not built in?)" bad
  fi
  return 0
}

# Spoof verified-boot markers in /proc/bootconfig (GKI). This only affects apps
# that read cmdline/bootconfig; it does NOT change the TEE's view. Best-effort.
priv_apply_cmdline() {
  priv_on privacy_cmdline_spoof 0 || { ui_row "Boot state (cmdline)" "spoof disabled by config"; return 0; }
  sb="$(susfs_tool)"; [ -z "$sb" ] && { echo "  ksu_susfs not found; cannot spoof cmdline."; return 1; }
  fake="${STATE_DIR}/fake_bootconfig.txt"
  if [ -r /proc/bootconfig ]; then
    cat /proc/bootconfig > "$fake" 2>/dev/null || { ui_row "Boot state (cmdline)" "cannot read /proc/bootconfig" bad; return 0; }
    sed -i 's/^androidboot.verifiedbootstate.*$/androidboot.verifiedbootstate = "green"/' "$fake" 2>/dev/null || true
    sed -i 's/^androidboot.vbmeta.device_state.*$/androidboot.vbmeta.device_state = "locked"/' "$fake" 2>/dev/null || true
    sed -i '/androidboot.verifiedbooterror/d;/androidboot.verifyerrorpart/d' "$fake" 2>/dev/null || true
    if "$sb" set_cmdline_or_bootconfig "$fake" >/dev/null 2>&1; then
      log "PRIVACY: bootconfig spoofed"
      ui_row "Boot state (cmdline)" "/proc/bootconfig verified-boot markers spoofed to locked/green" ok
    else
      ui_row "Boot state (cmdline)" "spoof not supported by this kernel" bad
    fi
  else
    ui_row "Boot state (cmdline)" "/proc/bootconfig not present; skipped" bad
  fi
  return 0
}

priv_apply_hide_mounts() {
  priv_on privacy_hide_mounts 1 || { ui_row "Root mounts" "disabled by config"; return 0; }
  # Reuse the existing, well-tested mount hider in common.sh.
  susfs_hide_mounts_apply
}

# ---- orchestration ----------------------------------------------------------

# Full privacy apply. Safe to call from post-fs-data (early) and boot-completed
# (late); path hiding especially wants to run after module mounts settle, so the
# boot-completed hook is the primary caller.
privacy_apply_all() {
  priv_on privacy_enable 1 || { echo "Privacy engine disabled (privacy_enable=0)."; return 0; }
  sb="$(susfs_tool)"
  if ui_on; then ui_sec "Privacy applied" "$(date '+%H:%M:%S')"; else echo "== X1 privacy apply =="; fi
  if [ -z "$sb" ]; then
    echo "  ksu_susfs binary NOT found. The privacy engine needs it."
    echo "  It is bundled at ox/bin/ksu_susfs; if this message appears the copy"
    echo "  was not installed with 0755 perms. Reflash the module."
    log "PRIVACY: aborted, no ksu_susfs"
    return 1
  fi
  priv_apply_path_allow
  priv_apply_paths
  priv_apply_rootdata
  priv_apply_susmap
  priv_apply_prio_filter
  priv_apply_avc_spoof
  priv_apply_uname
  priv_apply_cmdline
  priv_apply_hide_mounts
  date '+%F %T' > "$STATE_DIR/privacy.last" 2>/dev/null
  ui_on || echo "== done =="
  return 0
}

# A concise capability + state probe for the Hiding tab and diagnostics.
privacy_status() {
  sb="$(susfs_tool)"
  ui_sec "Privacy engine" "SUSFS hiding applied at every boot"
  ui_row "Engine" "$(priv_on privacy_enable 1 && echo on || echo off)" "$(priv_on privacy_enable 1 && echo ok || echo warn)"
  ui_row "Root driver" "$(root_impl_name)"
  if [ -n "$sb" ]; then
    ui_row "SUSFS" "$("$sb" show version 2>/dev/null | head -1)" ok
    _feat="$("$sb" show enabled_features 2>/dev/null)"; _have=""
    for _k in SUS_PATH SUS_MOUNT SUS_MAP SPOOF_UNAME SPOOF_CMDLINE PRIORITY_UID_FILTER; do
      case "$_feat" in *"$_k"*) _have="$_have $_k" ;; esac
    done
    [ -n "$_have" ] && ui_chips "Kernel features" "$_have" ok
  else
    ui_row "ksu_susfs" "not found" bad
  fi
  ui_row "Last applied" "$(cat "$STATE_DIR/privacy.last" 2>/dev/null || echo 'not yet this install')"
  ui_sec "What is hidden"
  ui_row "Hidden paths" "$(priv_default_loop_paths | grep -c .) re-hidden + $( [ -f "$PRIV_USER_PATHS" ] && grep -c . "$PRIV_USER_PATHS" || echo 0) yours"
  _o() { priv_on "$1" "$2" && echo on || echo off; }
  for kv in "privacy_susmap:1:Module maps" "privacy_avc_spoof:1:su in kernel log" "privacy_hide_mounts:1:Root mounts" "privacy_cmdline_spoof:0:Boot state (cmdline)"; do
    k="${kv%%:*}"; r="${kv#*:}"; d="${r%%:*}"; lab="${r#*:}"
    v="$(_o "$k" "$d")"; ui_row "$lab" "$v" "$( [ "$v" = on ] && echo ok)"
  done
  ui_row "Root app data folders" "$(priv_on privacy_hide_rootdata 1 && echo "on ($(priv_root_data_paths | grep -c .) folder(s))" || echo off)" "$(priv_on privacy_hide_rootdata 1 && echo ok)"
  _pc="$(priv_pkg_csv "$PRIV_ROOT_APPS $(cfg_get privacy_prio_apps "")")"
  if priv_on privacy_prio_filter 1; then ui_row "Priority probes" "$(echo "$_pc" | tr ',' '\n' | grep -c .) root app(s) hidden" ok
  else ui_row "Priority probes" "off"; fi
  [ -n "$_pc" ] && ui_chips "Root apps hidden" "$(echo "$_pc" | tr ',' ' ')"
  if [ -n "$(cfg_get privacy_uname_release "")$(cfg_get privacy_uname_version "")" ]; then _u="custom strings"; else _u="real strings"; fi
  ui_row "uname" "$(priv_on privacy_uname_spoof 1 && echo "spoof on ($_u)" || echo off)"
  _pa="$(cfg_get privacy_path_allow "")"
  ui_row "Path allow-list" "${_pa:-none (hidden from every app)}"
  ui_note "Revoke 'All files access' from apps you do not trust: SUSFS cannot hide a path from an app that can create it in shared storage." info
}

# Add / remove a user path from the persistent hide list.
privacy_add_path() {
  p="${1:-}"; [ -z "$p" ] && { echo "usage: privacy add-path <path>"; return 2; }
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  grep -qxF "$p" "$PRIV_USER_PATHS" 2>/dev/null || echo "$p" >> "$PRIV_USER_PATHS"
  sb="$(susfs_tool)"
  [ -n "$sb" ] && { "$sb" add_sus_path "$p" >/dev/null 2>&1 || "$sb" add_sus_path_loop "$p" >/dev/null 2>&1 || true; }
  echo "added: $p"
}

privacy_remove_path() {
  p="${1:-}"; [ -z "$p" ] && { echo "usage: privacy-remove-path <path>"; return 2; }
  [ -f "$PRIV_USER_PATHS" ] || { echo "no user paths"; return 0; }
  grep -vxF "$p" "$PRIV_USER_PATHS" > "$PRIV_USER_PATHS.tmp" 2>/dev/null
  mv -f "$PRIV_USER_PATHS.tmp" "$PRIV_USER_PATHS" 2>/dev/null
  echo "removed: $p (stays hidden until the next reboot)"
}

privacy_list_paths() {
  echo "default read-only:"; priv_default_paths | sed 's/^/  /'
  echo "default loop:"; priv_default_loop_paths | sed 's/^/  /'
  echo "user:"
  if [ -f "$PRIV_USER_PATHS" ]; then sed 's/^/  /' "$PRIV_USER_PATHS"; else echo "  (none)"; fi
}
