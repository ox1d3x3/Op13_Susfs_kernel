#!/system/bin/sh
# Ox Kernel Manager - common helpers
MODID="ox_op13_kernel_manager"
MODDIR="/data/adb/modules/$MODID"
STATE_DIR="/data/adb/ox_kernel_manager"
[ -z "${KSU_MODULE:-}" ] && export KSU_MODULE="$MODID"
LOG="$STATE_DIR/oxkm.log"
ORIG_DB="$STATE_DIR/orig.db"
ORIG_ZRAM="$STATE_DIR/orig_zram.prop"

umask 077
mkdir -p "$STATE_DIR" 2>/dev/null
chmod 700 "$STATE_DIR" 2>/dev/null || true

rotate_log() {
  [ -f "$LOG" ] || return 0
  size="$(wc -c < "$LOG" 2>/dev/null || echo 0)"
  [ -n "$size" ] || size=0
  if [ "$size" -gt 262144 ] 2>/dev/null; then
    mv -f "$LOG" "$LOG.1" 2>/dev/null || true
    : > "$LOG" 2>/dev/null || true
  fi
}
rotate_log

log() { printf '%s %s\n' "$(date '+%F %T')" "$*" >> "$LOG"; }

have() { command -v "$1" >/dev/null 2>&1; }

# ---- config (KernelSU module config if available; file fallback) ----
CFG_FILE="$STATE_DIR/config.prop"

cfg_get() {
  key="$1"; def="${2-}"
  if have ksud; then
    # In module scripts, KSU_MODULE is set by KernelSU (preferred).
    # In WebUI, caller should export KSU_MODULE manually.
    val="$(ksud module config get "$key" 2>/dev/null)"
    [ -n "$val" ] && { echo "$val"; return 0; }
  fi
  # fallback
  if [ -f "$CFG_FILE" ]; then
    val="$(grep -m1 "^${key}=" "$CFG_FILE" 2>/dev/null | sed 's/^[^=]*=//')"
    [ -n "$val" ] && { echo "$val"; return 0; }
  fi
  echo "$def"
}

cfg_set() {
  key="$1"; shift
  val="$*"
  if have ksud; then
    ksud module config set "$key" "$val" >/dev/null 2>&1 && return 0
  fi
  # fallback
  tmp="$CFG_FILE.tmp"
  ( [ -f "$CFG_FILE" ] && grep -v "^${key}=" "$CFG_FILE" || true; echo "${key}=${val}" ) > "$tmp" 2>/dev/null
  mv -f "$tmp" "$CFG_FILE" 2>/dev/null
}

cfg_set_temp() {
  key="$1"; shift
  val="$*"
  if have ksud; then
    ksud module config set --temp "$key" "$val" >/dev/null 2>&1 && return 0
  fi
  # fallback -> treat as persistent
  cfg_set "$key" "$val"
}

cfg_clear_temp() {
  if have ksud; then
    ksud module config clear --temp >/dev/null 2>&1 || true
  fi
}

# ---- safe writes / defaults ----
record_default() {
  p="$1"
  [ -e "$p" ] || return 0
  # already recorded?
  if [ -f "$ORIG_DB" ] && grep -qF "$p=" "$ORIG_DB" 2>/dev/null; then
    return 0
  fi
  v="$(cat "$p" 2>/dev/null | tr -d '\r')"
  printf '%s=%s\n' "$p" "$v" >> "$ORIG_DB" 2>/dev/null
}

restore_default() {
  p="$1"
  [ -f "$ORIG_DB" ] || return 0
  v="$(grep -m1 "^$p=" "$ORIG_DB" 2>/dev/null | sed 's/^[^=]*=//')"
  [ -n "$v" ] || return 0
  write_node "$p" "$v"
}

write_node() {
  p="$1"; v="$2"
  [ -e "$p" ] || return 0
  # some sysfs nodes are root-writable but show non-writable perms; try anyway
  echo "$v" > "$p" 2>/dev/null && { log "WRITE OK: $p <= $v"; return 0; }
  # v1.7.0: loop devices and read-only UFS queues legitimately reject scheduler
  # writes. Logging every one flooded the log (60+ lines per apply) and buried
  # real failures. Count them quietly instead.
  case "$p" in
    /sys/block/loop*/queue/scheduler|/sys/block/sd*/queue/scheduler)
      return 1 ;;
  esac
  log "WRITE FAIL: $p <= $v"
  return 1
}

# ---- kernel config helpers ----
# Android doesn't always ship zgrep; /proc/config.gz may exist but requires a decompressor.
KCFG_CACHE="$STATE_DIR/kconfig.cache"
KCFG_SRC=""
KCFG_SRC_FILE="$STATE_DIR/kconfig.src"

kcfg_prepare() {
  # Cache once per boot/session (best-effort). If cache exists and non-empty, reuse.
  if [ -s "$KCFG_CACHE" ]; then
    # restore src if available
    if [ -z "${KCFG_SRC:-}" ] && [ -f "$KCFG_SRC_FILE" ]; then
      KCFG_SRC="$(cat "$KCFG_SRC_FILE" 2>/dev/null | tr -d '\r')"
    fi
    # if still empty, infer likely source (cache may be from cached source)
    if [ -z "${KCFG_SRC:-}" ]; then
      if [ -r /proc/config ]; then
        KCFG_SRC="/proc/config (cached)"
      elif [ -r /proc/config.gz ]; then
        KCFG_SRC="/proc/config.gz (cached)"
      else
        KCFG_SRC="cached (unknown origin)"
      fi
      echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true
    fi
    return 0
  fi
  rm -f "$KCFG_CACHE" 2>/dev/null

  if [ -r /proc/config ]; then
    cat /proc/config > "$KCFG_CACHE" 2>/dev/null
    [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
  fi

  if [ -r /proc/config.gz ]; then
    # Prefer zcat if available
    if have zcat; then
      zcat /proc/config.gz > "$KCFG_CACHE" 2>/dev/null
      [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config.gz (zcat)"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
    fi
    # toybox often exists on Android (try both zcat and gunzip)
    if have toybox; then
      toybox zcat /proc/config.gz > "$KCFG_CACHE" 2>/dev/null
      [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config.gz (toybox zcat)"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
      toybox gunzip -c /proc/config.gz > "$KCFG_CACHE" 2>/dev/null
      [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config.gz (toybox gunzip)"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
    fi
    # gzip / gunzip (some ROMs ship these)
    if have gunzip; then
      gunzip -c /proc/config.gz > "$KCFG_CACHE" 2>/dev/null
      [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config.gz (gunzip)"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
    fi
    if have gzip; then
      gzip -dc /proc/config.gz > "$KCFG_CACHE" 2>/dev/null
      [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config.gz (gzip)"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
    fi
    # busybox fallback (common on rooted devices)
    if have busybox; then
      busybox zcat /proc/config.gz > "$KCFG_CACHE" 2>/dev/null
      [ -s "$KCFG_CACHE" ] && { KCFG_SRC="/proc/config.gz (busybox zcat)"; echo "$KCFG_SRC" > "$KCFG_SRC_FILE" 2>/dev/null || true; return 0; }
    fi
  fi

  rm -f "$KCFG_CACHE" 2>/dev/null
  return 1
}

cfg_available() {
  kcfg_prepare
}

kcfg_has() {
  k="$1"
  kcfg_prepare || return 2
  grep -qE "^${k}=(y|m)$" "$KCFG_CACHE" 2>/dev/null
}

kcfg_val() {
  k="$1"
  kcfg_prepare || { echo ""; return 1; }
  grep -m1 "^${k}=" "$KCFG_CACHE" 2>/dev/null | sed 's/^[^=]*=//'
}

kcfg_yn() {
  k="$1"
  if kcfg_has "$k"; then echo "enabled"; return 0; fi
  if kcfg_prepare; then
    # distinguish explicit "not set" if present
    if grep -q "^# ${k} is not set" "$KCFG_CACHE" 2>/dev/null; then
      echo "disabled"
    else
      echo "disabled"
    fi
  else
    echo "unknown (no readable kernel config)"
  fi
}



kcfg_any() {
  # Return first matching symbol for regex (e.g. 'BBG|BASEBAND')
  # prints symbol name and value line, e.g. CONFIG_X=y
  kcfg_prepare || return 1
  grep -m1 -E "^CONFIG_.*(${1}).*=" "$KCFG_CACHE" 2>/dev/null
}

# ---- derived detections ----
det_dev_debug() {
  # If any heavy debug/sanitizers are enabled, report ON
  if ! kcfg_prepare; then
    echo "unknown"
    return
  fi
  for s in CONFIG_DEBUG_KERNEL CONFIG_KASAN CONFIG_KASAN_HW_TAGS CONFIG_UBSAN CONFIG_UBSAN_SANITIZE_ALL CONFIG_KFENCE; do
    if kcfg_has "$s"; then echo "ON"; return; fi
  done
  echo "OFF"
}

det_iosched_default_cfg() {
  if ! kcfg_prepare; then echo "unknown"; return; fi
  if kcfg_has CONFIG_MQ_IOSCHED_DEFAULT_ADIOS; then echo "adios"; return; fi
  if kcfg_has CONFIG_MQ_IOSCHED_DEFAULT_DEADLINE; then echo "mq-deadline"; return; fi
  if kcfg_has CONFIG_MQ_IOSCHED_DEFAULT_KYBER; then echo "kyber"; return; fi
  if kcfg_has CONFIG_MQ_IOSCHED_DEFAULT_BFQ; then echo "bfq"; return; fi
  if kcfg_has CONFIG_MQ_IOSCHED_DEFAULT_NONE; then echo "none"; return; fi
  # Some trees use DEFAULT_IOSCHED
  v="$(kcfg_val CONFIG_DEFAULT_IOSCHED)"
  [ -n "$v" ] && { echo "$v" | tr -d '"'; return; }
  echo "unknown"
}

det_main_block_dev() {
  # Try root and /data mounts
  for mp in / /data; do
    dev="$(awk -v m="$mp" '$2==m{print $1; exit}' /proc/mounts 2>/dev/null)"
    [ -z "$dev" ] && continue
    case "$dev" in
      /dev/block/*)
        b="$(basename "$dev")"
        base=""
        case "$b" in
          dm-[0-9]*) base="$b" ;;
          mmcblk[0-9]p[0-9]*) base="${b%%p*}" ;;
          nvme[0-9]n[0-9]p[0-9]*) base="${b%%p*}" ;;
          sd[a-z][0-9]*) base="${b%%[0-9]*}" ;;
          sd[a-z]) base="$b" ;;
          *) base="$b" ;;
        esac
        if [ -r "/sys/block/$base/queue/scheduler" ]; then echo "$base"; return; fi
        ;;
    esac
  done
  # common fallbacks
  for b in sda mmcblk0 dm-0; do
    [ -r "/sys/block/$b/queue/scheduler" ] && { echo "$b"; return; }
  done
  echo ""
}

det_iosched_runtime() {
  b="$(det_main_block_dev)"
  [ -z "$b" ] && { echo "unknown"; return; }
  f="/sys/block/$b/queue/scheduler"
  line="$(cat "$f" 2>/dev/null | tr -d '\r')"
  cur="$(echo "$line" | awk '{for(i=1;i<=NF;i++) if($i ~ /^\[/){gsub(/[\[\]]/,"",$i); print $i; exit}}')"
  [ -n "$cur" ] && echo "${cur} (${b})" || echo "unknown (${b})"
}

det_zram_def_choice() {
  if ! kcfg_prepare; then echo "unknown"; return; fi
  if kcfg_has CONFIG_ZRAM_DEF_COMP_LZ4; then echo "lz4"; return; fi
  if kcfg_has CONFIG_ZRAM_DEF_COMP_LZO; then echo "lzo"; return; fi
  if kcfg_has CONFIG_ZRAM_DEF_COMP_LZORLE; then echo "lzo-rle"; return; fi
  if kcfg_has CONFIG_ZRAM_DEF_COMP_ZSTD; then echo "zstd"; return; fi
  if kcfg_has CONFIG_ZRAM_DEF_COMP_842; then echo "842"; return; fi
  v="$(kcfg_val CONFIG_ZRAM_DEF_COMP)"
  [ -n "$v" ] && echo "$v" | tr -d '"' && return
  echo "unknown"
}



kcfg_enabled_sym() {
  # $1=symbol, prints enabled/disabled/unknown
  kcfg_yn "$1"
}
# ---- runtime probes (fallback when config isn't readable) ----
rt_bbr() {
  f="/proc/sys/net/ipv4/tcp_available_congestion_control"
  [ -r "$f" ] || { echo "unknown"; return; }
  grep -qw "bbr" "$f" && echo "enabled" || echo "disabled"
}

rt_ipset() {
  [ -r /proc/net/ip_set ] && echo "enabled" || echo "unknown"
}

rt_ttl_target() {
  f="/proc/net/ip_tables_targets"
  [ -r "$f" ] || { echo "unknown"; return; }
  grep -qw "TTL" "$f" && echo "enabled" || echo "disabled"
}

rt_ttl_match() {
  f="/proc/net/ip_tables_matches"
  [ -r "$f" ] || { echo "unknown"; return; }
  grep -qw "ttl" "$f" && echo "enabled" || echo "disabled"
}

rt_adios() {
  found=0
  for s in /sys/block/*/queue/scheduler; do
    [ -r "$s" ] || continue
    grep -q "adios" "$s" 2>/dev/null && { found=1; break; }
  done
  [ $found -eq 1 ] && echo "enabled" || echo "unknown"
}


# ---- zram helpers ----

zram_cur_algo() {
  f="/sys/block/zram0/comp_algorithm"
  [ -r "$f" ] || { echo "n/a"; return 0; }
  # format: "lzo [lz4] zstd"
  cat "$f" 2>/dev/null | sed -n 's/.*\[\([^]]*\)\].*/\1/p'
}

zram_algo_list() {
  f="/sys/block/zram0/comp_algorithm"
  [ -r "$f" ] || { echo ""; return 0; }
  cat "$f" 2>/dev/null
}

zram_disksize() {
  f="/sys/block/zram0/disksize"
  [ -r "$f" ] || { echo ""; return 0; }
  cat "$f" 2>/dev/null
}

# v0.7.0: normalised list of algorithms THIS kernel actually supports.
# /sys/block/zram0/comp_algorithm looks like: "lzo lzo-rle [lz4] zstd"
# We strip the [] markers so the UI can offer only real options instead of a
# hard-coded list. Selecting an unsupported algorithm silently fails, which is
# what made lz4kd/lz4k/842 appear to "do nothing" on kernels built without the
# optional LZ4/ZSTD source patches.
zram_supported_algs() {
  raw="$(zram_algo_list)"
  [ -z "$raw" ] && { echo ""; return 0; }
  echo "$raw" | tr ' ' '\n' | sed 's/^\[//; s/\]$//' | grep -v '^$' | tr '\n' ' ' | sed 's/ $//'
}

zram_alg_supported() {
  want="$1"
  [ -z "$want" ] && return 1
  [ "$want" = "system" ] && return 0
  # NOTE: POSIX sh has no local variables, so this loop MUST use a namespaced
  # variable. An earlier draft used "a" and clobbered the caller's $a when
  # invoked from inside a "for a in ..." loop.
  for _zas_a in $(zram_supported_algs); do
    [ "$_zas_a" = "$want" ] && return 0
  done
  return 1
}

# v0.7.0: SUSFS state readout, so SUSFS problems are visible instead of guessed.
# v0.8.0: kernel feature control via ksud's official CLI.
# SukiSU/ReSukiSU expose six toggleable kernel features:
#   su_compat, kernel_umount, sulog, adb_root, selinux_hide, webview_zygote_umount
# selinux_hide matters most: the driver defines it as
#   bool ksu_selinux_hide_running = false;
# i.e. it is OFF until something enables it, so SELinux policy hiding stays
# inactive even on a kernel that fully supports it.
# We drive this through "ksud feature", the supported interface -- we do NOT
# poke the kernel directly.
ksud_bin() {
  for p in /data/adb/ksud /data/adb/ksu/bin/ksud /system/bin/ksud; do
    [ -x "$p" ] && { echo "$p"; return 0; }
  done
  command -v ksud 2>/dev/null && return 0
  echo ""
}

feature_supported() {
  kb="$(ksud_bin)"; [ -z "$kb" ] && return 1
  "$kb" feature status "$1" 2>/dev/null | grep -qi "support" || return 1
  return 0
}

feature_get() {
  kb="$(ksud_bin)"; [ -z "$kb" ] && { echo "n/a (ksud not found)"; return 0; }
  out="$("$kb" feature get "$1" 2>/dev/null)"
  [ -z "$out" ] && { echo "unknown"; return 0; }
  # v1.6.0 PARSE FIX. `ksud feature get` prints FOUR lines:
  #   Feature: su_compat (0)     <- (0) is the feature ID, NOT the value
  #   Description: ...
  #   Value: 1                   <- the real value
  #   Status: enabled
  # Earlier versions kept only the first line, so the ID was mistaken for the
  # value ("su_compat (0)" read as "disabled"). Parse Value/Status instead.
  case "$out" in
    *"not supported"*) echo "unsupported"; return 0 ;;
  esac
  val="$(echo "$out" | tr -d '\r' | sed -n 's/^Value:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -1)"
  st="$(echo "$out" | tr -d '\r' | sed -n 's/^Status:[[:space:]]*\(.*\)$/\1/p' | head -1)"
  if [ -n "$val" ]; then
    echo "${val} (${st:-unknown})"
    return 0
  fi
  echo "$out" | tr -d '\r' | head -1
}

# v1.6.0: machine-readable value only ("1"/"0"/""), for the WebUI switches.
feature_value() {
  kb="$(ksud_bin)"; [ -z "$kb" ] && { echo ""; return 0; }
  "$kb" feature get "$1" 2>/dev/null | tr -d '\r' \
    | sed -n 's/^Value:[[:space:]]*\([0-9][0-9]*\).*/\1/p' | head -1
}

# v1.5.0: register this module as a manager of the features we control.
# ksud's set_feature() refuses a write when the feature is claimed by a module
# and the caller's KSU_MODULE is not among the claimants:
#   if caller_module.is_empty() || !managing_modules.contains(&&caller_module) { bail!(...) }
# Modules claim features through "manage.<feature>=true" config keys. Registering
# puts us in managing_modules, so our authorized writes are accepted.
# NOTE: this does not evict another module that also claims the feature -- if
# susfs4ksu claims su_compat too, both are claimants and each boot the last
# writer wins. Removing the duplicate module is still the correct fix.
# v2.3.0 -- THE su REGRESSION WAS THIS MODULE.
# Evidence: with the module ENABLED `su` fails from every shell; DISABLED it
# works, on both SukiSU and ReSukiSU, with a workflow byte-identical to the
# known-good build 206.
#
# Two mechanisms, both ours:
#  1. feature_claim() wrote manage.<feature>=true into our ksud module config.
#     ksud's init_features() then REMOVES those features from the boot config
#     ("Skipping managed feature ... controlled by module") and reports them as
#     [MODULE_MANAGED] "forced to 0 on initialization" -- so the driver's own
#     defaults stop being applied and the feature's static_branch state is no
#     longer what the kernel expects.
#  2. We asserted kernel_umount / selinux_hide / su_compat on every boot. The
#     SUSFS-inlined hook in fs/exec.c skips the su redirect for any process
#     flagged umounted, so forcing kernel_umount on removes `su` from shells.
#
# Fix: never claim features, and never assert them unless the user explicitly
# asks. This also UNDOES claims already written to the device.
# v2.6.0: hide root-managed mounts from apps ("1 critical mount signal").
# Detectors read /proc/<pid>/mountinfo and look for KSU/module mounts. The kernel
# gives us the mechanism; something in userspace must enumerate the live mounts
# and register them. sidex15's susfs module does exactly this, which is why
# installing it made your Mount finding disappear.
#
# We use ksud's OWN CLI -- `ksud kernel umount add <mnt> --flags 2` (MNT_DETACH)
# -- verified present in userspace/ksud/src/cli.rs (enum UmountOp::Add). That is
# the supported interface and works on SukiSU Ultra AND ReSukiSU, unlike
# `ksud feature set` which we refuse on ReSukiSU.
#
# Mount-ID heuristic is taken from sidex15: newer SUSFS mount IDs start in the
# 500k / 2b range, older ones in the 100k / 300k range.
susfs_mount_list() {
  # v2.11.1: match the kernel's own constant. SUSFS 2.x gives mounts created by
  # KSU an ID >= DEFAULT_KSU_MNT_ID (2000000000, susfs_def.h); lines tagged KSU
  # are included too. This is the same selector CCTV18's reference module uses.
  [ -r /proc/1/mountinfo ] || return 0
  awk '$1 >= 2000000000 || / KSU / {print $5}' /proc/1/mountinfo 2>/dev/null | sort -u
}

mount_hide_apply() {
  kb="$(ksud_bin)"
  [ -z "$kb" ] && { echo "ksud not found; cannot register umounts"; return 1; }
  n=0; f=0
  for _mp in $(susfs_mount_list); do
    [ -z "$_mp" ] && continue
    # v2.8.0: the real device list contained /system/bin, /system/priv-app and
    # /apex/... . Detaching those from an app namespace can break the app or the
    # runtime, and 7 of 11 registrations failed because of entries like these.
    # Only register paths that are safe to detach per-app.
    case "$_mp" in
      /|/system|/vendor|/product|/data|/odm|/my_product) continue ;;
      /system/bin|/system/bin/*|/system/xbin|/system/xbin/*) continue ;;
      /system/priv-app|/system/priv-app/*|/system/app|/system/app/*) continue ;;
      /apex|/apex/*) continue ;;
      /system/lib|/system/lib/*|/system/lib64|/system/lib64/*) continue ;;
    esac
    if "$kb" kernel umount add "$_mp" --flags 2 >/dev/null 2>&1; then
      n=$((n+1))
    else
      f=$((f+1))
    fi
  done
  log "MOUNTHIDE: registered=$n failed=$f"
  echo "Registered $n mount(s) for per-app umount ($f failed)."
  [ "$n" = "0" ] && echo "  (none found -- either already hidden, or no module mounts present)"
  return 0
}

# v2.8.0: hide sus mounts from the process mount table.
# Registering per-app umounts (above) is NOT what clears the detector's
# "visible process mount table contains a root-managed mount token" finding.
# That needs SUSFS to hide the mounts outright. sidex15's module does it with
# the raw ksu_susfs binary; ksud exposes the same thing officially:
#     ksud susfs hide-sus-mnts-for-non-su-procs 1
#     ksud susfs config set hide_sus_mounts_for_all_procs true
#     ksud susfs module install     (regenerates ksud's own susfs_manager)
# Using ksud means we do NOT need the ksu_susfs binary and we do not fight
# ksud's susfs_manager -- we drive it.
# v2.9.0: locate the ksu_susfs helper binary.
# Confirmed on-device: this ksud reports "not supported" for
# hide-sus-mnts-for-non-su-procs (ReSukiSU's ksud has no susfs command surface;
# only `susfs status` responds). The operation that actually hides mounts from
# /proc/<pid>/mountinfo therefore has to go through the ksu_susfs binary, which
# is what sidex15's module installs and uses.
susfs_bin() {
  # v2.11.1 FIX: the module's own bundled tool comes FIRST. Before this, mount
  # hiding only looked for sidex15's install paths, so on ReSukiSU without that
  # module it reported "NOT APPLIED" even though ox/bin/ksu_susfs was present.
  for b in "$MODDIR/ox/bin/ksu_susfs" /data/adb/ksu/bin/ksu_susfs \
           /data/adb/modules/susfs4ksu/tools/ksu_susfs /data/adb/ksu/ksu_susfs \
           /system/bin/ksu_susfs; do
    [ -x "$b" ] && { echo "$b"; return 0; }
  done
  echo ""
}

# Hide root-managed mounts from the process mount table.
# Order: ksud CLI (SukiSU) -> ksu_susfs binary (works everywhere) -> report.
susfs_hide_mounts_apply() {
  # v2.11.1: only the command the pinned SUSFS kernel actually implements.
  # susfs_def.h exposes CMD_SUSFS_HIDE_SUS_MNTS_FOR_NON_SU_PROCS; there is no
  # "all_procs" variant, and CMD_SUSFS_ADD_SUS_MOUNT is marked deprecated (KSU
  # mounts are flagged automatically by mount ID). Success is judged by the
  # tool's exit code, which ksu_susfs sets from the kernel's own result.
  kb="$(ksud_bin)"; sb="$(susfs_bin)"
  if [ -n "$sb" ]; then
    if "$sb" hide_sus_mnts_for_non_su_procs 1 >/dev/null 2>&1; then
      ui_row "Root mounts" "hidden from apps (SUSFS)" ok
      log "SUSFSHIDE: non_su_procs=1 via $sb"
      return 0
    fi
    _ox_mh_tool_failed=1
  fi
  # SukiSU v4.2 ksud exposes the same kernel call through its own CLI.
  if [ -n "$kb" ] && "$kb" susfs hide-sus-mnts-for-non-su-procs 1 >/dev/null 2>&1; then
    ui_row "Root mounts" "hidden from apps (via ksud)" ok
    log "SUSFSHIDE: non_su_procs=1 via ksud"
    return 0
  fi
  ui_row "Root mounts" "not hidden: no working SUSFS interface" bad
  [ -z "$sb" ] && ui_note "ksu_susfs not found in the module; reflash it." bad
  log "SUSFSHIDE: not applied ksud=${kb:-none} susfsbin=${sb:-none}"
  return 1
}

# v2.9.0: probe which susfs interfaces this device actually supports.
susfs_capabilities() {
  # v2.11.1: read-only probe. The old version ENABLED mount hiding while
  # claiming to only test for it.
  kb="$(ksud_bin)"; sb="$(susfs_bin)"
  echo "  ksud            : ${kb:-not found}"
  echo "  ksu_susfs binary: ${sb:-NOT FOUND}"
  if [ -n "$sb" ]; then
    echo "  susfs version   : $("$sb" show version 2>/dev/null | head -1)"
    echo "  kernel features :"
    "$sb" show enabled_features 2>/dev/null | sed 's/^/    /' | head -20
  fi
}

susfs_hide_report() {
  kb="$(ksud_bin)"; [ -z "$kb" ] && { echo "  (ksud not found)"; return 0; }
  echo "  susfs status : $("$kb" susfs status 2>&1 | head -1)"
  echo "  susfs config :"
  "$kb" susfs config list 2>/dev/null | sed 's/^/    /' | head -12
}

mount_hide_report() {
  echo "  live root-managed mounts:"
  _l="$(susfs_mount_list)"
  if [ -n "$_l" ]; then echo "$_l" | sed 's/^/    /'; else echo "    (none visible in /proc/1/mountinfo)"; fi
}

# v2.14.0: detect which root implementation is running.
# Returns: bakasu | nova | sukisu | unknown   ("resukisu" is accepted as an alias
# of bakasu everywhere, because BakaSU still ships the com.resukisu.resukisu
# manager package).
#
# Order, most reliable first:
#  1. kernel symbols. Each driver has a function the other does not:
#       BakaSU  : ksu_start_apatch_conflict_check   (kernel/compat/apatch_conflict.c)
#       Nova    : ksu_register_extension_handler    (kernel/extension/extension.c)
#     This reads what is actually running, not which manager app happens to be
#     installed (both managers can be installed at once).
#  2. manager package from /data/system/packages.list (no `pm` spawn: fast).
#  3. ksud banner, then dmesg.
# The answer is cached per boot in $STATE_DIR/rootimpl.cache, so the WebUI and
# every helper that asks pay for the scan once.
OX_RI_CACHE="$STATE_DIR/rootimpl.cache"
root_impl() {
  if [ -n "${OX_ROOT_IMPL_CACHE:-}" ]; then echo "$OX_ROOT_IMPL_CACHE"; return 0; fi
  _bid="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)"
  if [ -n "$_bid" ] && [ -s "$OX_RI_CACHE" ]; then
    _c="$(cat "$OX_RI_CACHE" 2>/dev/null)"
    case "$_c" in "$_bid "*) OX_ROOT_IMPL_CACHE="${_c#* }"; echo "$OX_ROOT_IMPL_CACHE"; return 0 ;; esac
  fi
  _impl="unknown"
  if [ -r /proc/kallsyms ]; then
    case "$(grep -oE ' (ksu_start_apatch_conflict_check|ksu_register_extension_handler)$' /proc/kallsyms 2>/dev/null | head -2)" in
      *ksu_start_apatch_conflict_check*) _impl="bakasu" ;;
      *ksu_register_extension_handler*)  _impl="nova" ;;
    esac
  fi
  if [ "$_impl" = "unknown" ]; then
    _pl="$(cut -d' ' -f1 /data/system/packages.list 2>/dev/null)"
    [ -z "$_pl" ] && _pl="$(pm list packages 2>/dev/null | sed 's/^package://')"
    if echo "$_pl" | grep -qx "com.sukisu.nova"; then _impl="nova"
    elif echo "$_pl" | grep -qx "com.resukisu.resukisu"; then _impl="bakasu"
    elif echo "$_pl" | grep -qx "com.sukisu.ultra"; then _impl="sukisu"
    fi
  fi
  if [ "$_impl" = "unknown" ]; then
    _kb="$(ksud_bin)"
    if [ -n "$_kb" ]; then
      case "$("$_kb" -V 2>/dev/null; "$_kb" version 2>/dev/null)" in
        *BakaSU*|*bakasu*|*ReSukiSU*|*resukisu*) _impl="bakasu" ;;
        *Nova*|*nova*) _impl="nova" ;;
        *SukiSU*|*sukisu*) _impl="sukisu" ;;
      esac
    fi
  fi
  if [ "$_impl" = "unknown" ]; then
    case "$(dmesg 2>/dev/null | grep -iE 'BakaSU|ReSukiSU|SukiSU|Nova' | tail -5)" in
      *BakaSU*|*ReSukiSU*) _impl="bakasu" ;;
      *Nova*) _impl="nova" ;;
      *SukiSU*) _impl="sukisu" ;;
    esac
  fi
  [ -n "$_bid" ] && [ "$_impl" != "unknown" ] && echo "$_bid $_impl" > "$OX_RI_CACHE" 2>/dev/null
  OX_ROOT_IMPL_CACHE="$_impl"
  echo "$_impl"
}

# Human-readable name for messages and the WebUI.
root_impl_name() {
  case "$(root_impl)" in
    bakasu|resukisu) echo "BakaSU" ;;
    nova)   echo "SukiSU Nova" ;;
    sukisu) echo "SukiSU Ultra" ;;
    *)      echo "unknown root" ;;
  esac
}

# v2.5.0 / v2.14.0: is it SAFE for this module to change kernel feature flags?
# Allowed on SukiSU Ultra (tested) and SukiSU Nova (same code base, renamed),
# and only when the user flips a switch -- boot never forces a feature unless
# the user stored an explicit value. Refused on BakaSU (formerly ReSukiSU) and on
# anything we cannot identify: forcing these flags from a module breaks rooting
# there.
feature_writes_allowed() {
  case "$(root_impl)" in
    sukisu|nova) return 0 ;;
    *)           return 1 ;;
  esac
}

feature_unclaim() {
  for f in su_compat kernel_umount selinux_hide; do
    ksud module config unset "manage.$f" >/dev/null 2>&1 \
      || ksud module config set "manage.$f" "false" >/dev/null 2>&1 || true
  done
}

feature_claims_report() {
  for f in su_compat kernel_umount selinux_hide; do
    v="$(ksud module config get "manage.$f" 2>/dev/null)"
    printf "  manage.%-15s %s\n" "$f" "${v:-unset}"
  done
}

feature_set() {
  kb="$(ksud_bin)"
  [ -z "$kb" ] && { echo "ksud not found; cannot set $1"; return 1; }
  # v2.5.0 SAFETY GATE. Every write goes through here, so this one check covers
  # boot-apply, the dispatcher and the WebUI alike.
  if ! feature_writes_allowed; then
    echo "REFUSED: kernel feature changes are disabled on $(root_impl_name)."
    echo "  Forcing these flags from a module breaks rooting on BakaSU"
    echo "  (the same failure seen with sidex15's susfs module)."
    echo "  Use the root manager's own controls instead."
    log "FEATURE: refused $1=$2 on $(root_impl)"
    return 3
  fi
  case "$2" in 0|1) ;; *) echo "invalid value '$2' (use 0 or 1)"; return 2;; esac
  # v1.4.0: two fixes for "toggle does nothing".
  # (1) ksud refuses to set a feature that another MODULE manages, unless the
  #     caller identifies itself via the KSU_MODULE env var (checked in ksud's
  #     set_feature). We export our own module id so our writes are authorized.
  # (2) the real failure reason is on stderr; capture and surface it instead of
  #     discarding it, so a managed-by-another-module conflict is visible.
  out="$(KSU_MODULE="${MODID:-ox_op13_kernel_manager}" "$kb" feature set "$1" "$2" 2>&1)"
  rc=$?
  if [ "$rc" = "0" ]; then
    log "FEATURE: set $1=$2"
    echo "$out"
    return 0
  fi
  echo "FAILED to set $1=$2: $out"
  case "$out" in
    *"managed by module"*)
      echo "  -> Another module has claimed this feature. If it is susfs4ksu, its"
      echo "     job is already covered by SukiSU's built-in susfs_manager. Remove"
      echo "     susfs4ksu (Hiding tab shows the conflict) and reboot, then retry."
      ;;
  esac
  return 1
}

feature_list() {
  kb="$(ksud_bin)"; [ -z "$kb" ] && { echo "ksud not found"; return 0; }
  "$kb" feature list 2>/dev/null
}

# v0.8.0: detect MULTIPLE userspace SUSFS configurators.
# SukiSU's ksud generates and manages its own module at
#   /data/adb/modules/susfs_manager
# A second module that also issues ksu_susfs commands (e.g. sidex15's
# susfs4ksu, or CCTV18's demo susfs4ksu) means two things writing the same
# SUSFS state, which produces inconsistent hiding. Report it rather than
# silently fighting over it.
susfs_configurators() {
  found=""
  [ -d /data/adb/modules/susfs_manager ] && found="susfs_manager(ksud)"
  for m in /data/adb/modules/*/; do
    [ -d "$m" ] || continue
    id="$(basename "$m")"
    [ "$id" = "susfs_manager" ] && continue
    if grep -rqs "ksu_susfs" "$m" 2>/dev/null; then
      found="$found ${id}"
    fi
  done
  [ -z "$found" ] && echo "none" || echo "$found"
}

susfs_conflict_warning() {
  c="$(susfs_configurators)"
  n=0
  for _x in $c; do n=$((n+1)); done
  if [ "$n" -gt 1 ]; then
    echo "WARNING: $n SUSFS configurators active ($c). Keep only one -- ksud's susfs_manager is built in on SukiSU/ReSukiSU."
    return 0
  fi
  return 1
}

gms_refresh() {
  killed=0
  for pkg in com.google.android.gms com.android.vending; do
    pkill -f "$pkg" 2>/dev/null && killed=$((killed+1))
  done
  am force-stop com.google.android.gms 2>/dev/null || true
  echo "Restarted Play Services / Store (matched $killed groups)."
  echo "Re-open your integrity checker for a fresh attestation."
}

susfs_state() {
  if [ -r /sys/fs/susfs/version ]; then
    echo "active ($(cat /sys/fs/susfs/version 2>/dev/null))"
    return 0
  fi
  _sb="$(susfs_bin)"
  if [ -n "$_sb" ]; then
    v="$("$_sb" show version 2>/dev/null | head -1)"
    [ -n "$v" ] && { echo "active ($v)"; return 0; }
  fi
  if dmesg 2>/dev/null | grep -qi susfs; then
    echo "present (kernel reports susfs)"
    return 0
  fi
  echo "unknown (no readable susfs interface)"
}

zram_swapdev() {
  if [ -e /dev/block/zram0 ]; then echo "/dev/block/zram0"; return; fi
  if [ -e /dev/zram0 ]; then echo "/dev/zram0"; return; fi
  echo ""
}

zram_swapon() {
  grep -qE '(^|[[:space:]])/dev/(block/)?zram0([[:space:]]|$)' /proc/swaps 2>/dev/null
}

# tool wrappers.
# v2.14.1 FIX: module scripts run under the root manager's busybox, so a bare
# `swapon` is busybox's -- and that build has no -p (priority) option. It
# printed its help text and swap never came on, every boot. Android's own
# toybox tools (what an adb shell uses, and what worked by hand) come first now,
# and each step falls through to the next tool until one succeeds.
_ox_tb() { for _t in /system/bin/toybox toybox; do command -v "$_t" >/dev/null 2>&1 && { echo "$_t"; return 0; }; done; return 1; }
run_mkswap() {
  _tb="$(_ox_tb)"
  [ -n "$_tb" ] && "$_tb" mkswap "$1" && return 0
  [ -x /system/bin/mkswap ] && /system/bin/mkswap "$1" && return 0
  have busybox && busybox mkswap "$1" && return 0
  return 1
}
run_swapon() {
  _prio="${2:-32767}"; _tb="$(_ox_tb)"
  [ -n "$_tb" ] && "$_tb" swapon -p "$_prio" "$1" && return 0
  [ -x /system/bin/swapon ] && /system/bin/swapon -p "$_prio" "$1" && return 0
  have busybox && busybox swapon -p "$_prio" "$1" 2>/dev/null && return 0
  # last resort: no priority (zram is the only swap device anyway)
  [ -n "$_tb" ] && "$_tb" swapon "$1" && return 0
  have busybox && busybox swapon "$1" && return 0
  return 1
}
run_swapoff() {
  _tb="$(_ox_tb)"
  [ -n "$_tb" ] && "$_tb" swapoff "$1" && return 0
  [ -x /system/bin/swapoff ] && /system/bin/swapoff "$1" && return 0
  have busybox && busybox swapoff "$1" && return 0
  return 1
}

# Capture original zram state once (algo + disksize)
zram_capture_orig() {
  [ -f "$ORIG_ZRAM" ] && return 0
  [ -r /sys/block/zram0/comp_algorithm ] || return 0
  algo="$(zram_cur_algo)"
  size="$(zram_disksize)"
  printf 'orig_algo=%s\norig_size=%s\n' "$algo" "$size" > "$ORIG_ZRAM" 2>/dev/null
}

zram_get_orig() {
  key="$1"
  [ -f "$ORIG_ZRAM" ] || return 1
  grep -m1 "^${key}=" "$ORIG_ZRAM" 2>/dev/null | sed 's/^[^=]*=//'
}

# ---- live stats (battery/thermal) ----
batt_path() { echo "/sys/class/power_supply/battery/$1"; }
batt_read() { p="$(batt_path "$1")"; [ -r "$p" ] && cat "$p" 2>/dev/null; }
batt_int() { v="$(batt_read "$1" | tr -d '\r')"; echo "${v:-0}"; }
batt_status() { batt_read status | tr -d '\r'; }
batt_temp_c() {
  t="$(batt_int temp)"
  # Some kernels report tenths of degree C (e.g. 320) and some milli (32000)
  if [ "$t" -gt 2000 ]; then echo "$((t/1000))"; else echo "$((t/10))"; fi
}
batt_voltage_v() {
  v="$(batt_int voltage_now)"
  # usually microvolts
  if [ "$v" -gt 1000000 ]; then
    # microvolts -> volts with 3 decimals (shell-safe)
    echo "$(printf '%s.%03d' "$((v/1000000))" "$(((v%1000000)/1000))")"
  else
    echo "$v"
  fi
}
batt_current_ma() {
  c="$(batt_int current_now)"
  # Units vary by kernel: usually microamps (uA), sometimes milliamps (mA)
  # Normalize output to signed mA (integer).
  sign=""
  if [ "${c#-}" != "$c" ]; then sign="-"; c="${c#-}"; fi
  [ -z "$c" ] && c=0
  # Heuristic: > 20000 => uA; else mA
  if [ "$c" -gt 20000 ] 2>/dev/null; then
    echo "${sign}$((c/1000))"
  else
    echo "${sign}${c}"
  fi
}
batt_power_w() {
  c="$(batt_int current_now)"
  v="$(batt_int voltage_now)"
  # Units vary: current_now may be uA or mA; voltage_now may be uV or mV.
  # Compute signed Watts with 2 decimals using awk (portable + avoids overflow).
  awk -v c="$c" -v v="$v" 'BEGIN{
    if(c==""||v==""){print "0.00"; exit}
    sign=1
    if(c<0){sign=-1; c=-c}
    # infer current units
    if(c>20000){ I=c/1000000.0 } else { I=c/1000.0 }  # uA->A or mA->A
    # infer voltage units
    if(v>1000000){ V=v/1000000.0 } else if(v>10000){ V=v/1000.0 } else { V=v/1000.0 }
    P=I*V*sign
    if(P==0){printf "0.00"; exit}
    printf "%.2f", P
  }'
}

THERM_CACHE="$STATE_DIR/thermal.cache"

thermal_cpu_pick() {
  # Return "type|tempC" for best CPU/SOC related sensor (non-zero), or empty.
  best=""
  bestt=""
  for z in /sys/class/thermal/thermal_zone*; do
    [ -d "$z" ] || continue
    [ -r "$z/type" ] || continue
    typ="$(cat "$z/type" 2>/dev/null | tr -d '\r')"
    low="$(echo "$typ" | tr 'A-Z' 'a-z')"
    echo "$low" | grep -Eq "(cpu|cpuss|tsens|ap|cluster|soc)" || continue
    [ -r "$z/temp" ] || continue
    val="$(cat "$z/temp" 2>/dev/null | tr -d '\r')"
    [ -n "$val" ] || continue
    # convert to C; most are milliC
    if [ "$val" -gt 2000 ] 2>/dev/null; then tc=$((val/1000)); else tc=$val; fi
    [ "$tc" -gt 0 ] 2>/dev/null || continue
    if [ -z "$best" ] || [ "$tc" -gt "$best" ] 2>/dev/null; then
      best="$tc"; bestt="$typ"
    fi
  done
  [ -n "$best" ] && echo "$bestt|$best"
}

thermal_build_cache() {
  # Build a list of "prio|zone_path|type" and keep the best ones.
  tmp="$STATE_DIR/.thermcache.tmp"
  : > "$tmp" 2>/dev/null || true
  for z in /sys/class/thermal/thermal_zone*; do
    [ -d "$z" ] || continue
    tfile="$z/type"
    [ -r "$tfile" ] || continue
    typ="$(cat "$tfile" 2>/dev/null | tr -d '\r')"
    low="$(echo "$typ" | tr 'A-Z' 'a-z')"
    pr=50
    echo "$low" | grep -q "batt" && pr=1
    echo "$low" | grep -Eq "(skin|shell|case)" && pr=2
    echo "$low" | grep -Eq "(cpu|cpuss|tsens|ap|cluster)" && pr=3
    echo "$low" | grep -Eq "(soc|ddr|mem)" && pr=4
    echo "$low" | grep -Eq "(gpu|graphics)" && pr=5
    echo "$low" | grep -Eq "(pmic|qcom|xo|charger)" && pr=6
    printf '%02d|%s|%s\n' "$pr" "$z" "$typ" >> "$tmp" 2>/dev/null || true
  done

  : > "$THERM_CACHE" 2>/dev/null || true
  if have sort; then
    sort "$tmp" 2>/dev/null | head -n 16 | cut -d'|' -f2- >> "$THERM_CACHE" 2>/dev/null || true
  else
    head -n 16 "$tmp" 2>/dev/null | cut -d'|' -f2- >> "$THERM_CACHE" 2>/dev/null || true
  fi
  rm -f "$tmp" 2>/dev/null || true
}

thermal_live() {
  # Print cached zones in priority order: "type: tempC"
  n="${1:-6}"
  [ -s "$THERM_CACHE" ] || thermal_build_cache
  i=0
  while IFS='|' read -r z typ; do
    [ -d "$z" ] || continue
    xfile="$z/temp"
    [ -r "$xfile" ] || continue
    val="$(cat "$xfile" 2>/dev/null | tr -d '
')"
    [ -n "$val" ] || continue
    if [ "$val" -gt 2000 ] 2>/dev/null; then tc=$((val/1000)); else tc=$val; fi
    # skip bogus/inactive sensors (0C, negatives, -273 etc)
    [ "$tc" -gt 0 ] 2>/dev/null || continue
    ui_row "$typ" "${tc}°C" "$(tone_temp "$tc" 45 55)"
    i=$((i+1))
    [ "$i" -ge "$n" ] && break
  done < "$THERM_CACHE"
}

thermal_dump() {
  # Cached + CPU summary
  n="${1:-8}"
  cpu="$(thermal_cpu_pick)"
  if [ -n "$cpu" ]; then
    ctyp="${cpu%|*}"; ctc="${cpu#*|}"
    ui_row "CPU ($ctyp)" "${ctc}°C" "$(tone_temp "$ctc" 75 90)"
    # Print remaining sensors (one less line to keep output compact)
    if [ "$n" -gt 1 ] 2>/dev/null; then thermal_live "$((n-1))"; else thermal_live 1; fi
  else
    ui_row "CPU" "n/a"
    thermal_live "$n"
  fi
}


# ---- charging bypass / pause (best-effort) ----
charge_nodes_detect() {
  # echo "mode node" where mode is bypass|enable|suspend|none
  # 1) explicit bypass nodes (vendor kernels)
  for p in \
    /sys/class/oplus_chg/battery/bypass_chg_enable \
    /sys/class/oplus_chg/battery/bypass_enable \
    /sys/class/oplus_chg/battery/batt_bypass \
    /sys/class/power_supply/battery/bypass_chg_enable \
    /sys/class/power_supply/battery/bypass_enable ; do
    [ -w "$p" ] && { echo "bypass $p"; return 0; }
  done
  # 2) charging enable/disable (pause charging)
  for p in \
    /sys/class/oplus_chg/battery/mmi_charging_enable \
    /sys/class/oplus_chg/battery/batt_charge_enable \
    /sys/class/power_supply/battery/charging_enabled \
    /sys/class/power_supply/battery/batt_charging_enabled \
    /sys/class/power_supply/battery/battery_charging_enabled \
    /sys/class/power_supply/battery/charge_disable ; do
    [ -w "$p" ] && { echo "enable $p"; return 0; }
  done
  # 3) input suspend on usb/wireless
  for p in \
    /sys/class/power_supply/usb/input_suspend \
    /sys/class/power_supply/wireless/input_suspend \
    /sys/class/power_supply/battery/input_suspend ; do
    [ -w "$p" ] && { echo "suspend $p"; return 0; }
  done
  echo "none -"
  return 1
}

charge_apply_mode() {
  mode="${1:-normal}"
  set -- $(charge_nodes_detect)
  kind="$1"; node="$2"
  echo "$kind $node" > "$STATE_DIR/charge.node" 2>/dev/null || true

  # best-effort online check (do not require)
  usb_on="$(cat /sys/class/power_supply/usb/online 2>/dev/null | tr -d '\r')"
  wl_on="$(cat /sys/class/power_supply/wireless/online 2>/dev/null | tr -d '\r')"
  online="0"
  [ "$usb_on" = "1" ] && online="1"
  [ "$wl_on" = "1" ] && online="1"

  case "$mode" in
    normal)
      case "$kind" in
        bypass) echo 0 > "$node" 2>/dev/null || true ;;
        enable)
          # v2.18.2: charge_disable is inverse. Writing 1 here (every boot, in the
          # default "normal" mode) switched charging OFF on phones that only have it.
          case "$(basename "$node")" in
            charge_disable) echo 0 > "$node" 2>/dev/null || true ;;
            *) echo 1 > "$node" 2>/dev/null || true ;;
          esac
          ;;
        suspend) echo 0 > "$node" 2>/dev/null || true ;;
      esac
      log "CHG: mode=normal kind=$kind node=$node online=$online"
      ;;
    bypass)
      if [ "$kind" = "bypass" ]; then
        echo 1 > "$node" 2>/dev/null || true
        # ensure not suspended
        [ -w /sys/class/power_supply/usb/input_suspend ] && echo 0 > /sys/class/power_supply/usb/input_suspend 2>/dev/null || true
        [ -w /sys/class/power_supply/wireless/input_suspend ] && echo 0 > /sys/class/power_supply/wireless/input_suspend 2>/dev/null || true
        log "CHG: mode=bypass (native) node=$node online=$online"
        return 0
      fi
      # fallback to pause
      charge_apply_mode pause
      ;;
    pause)
      case "$kind" in
        enable)
          # Some nodes are inverse (charge_disable). Try both safely.
          case "$(basename "$node")" in
            charge_disable) echo 1 > "$node" 2>/dev/null || true ;;
            *) echo 0 > "$node" 2>/dev/null || true ;;
          esac
          ;;
        suspend) echo 1 > "$node" 2>/dev/null || true ;;
        bypass) echo 0 > "$node" 2>/dev/null || true ;;
      esac
      log "CHG: mode=pause kind=$kind node=$node online=$online"
      ;;
    *)
      log "CHG: unknown mode=$mode"
      ;;
  esac
  return 0
}

charge_status_line() {
  mode="$(cfg_get charge_mode "normal")"
  if [ -f "$STATE_DIR/charge.node" ]; then
    nn="$(cat "$STATE_DIR/charge.node" 2>/dev/null | tr -d '\r')"
  else
    nn="$(charge_nodes_detect | tr -d '\r')"
  fi
  echo "  Charge mode: $mode | node: $nn"
}

# ---- profile original capture/restore (used by balanced) ----
ORIG_ONCE_FLAG="$STATE_DIR/orig.once"

_sched_cur() {
  # Extract current scheduler name from scheduler list
  # example: "mq-deadline [none] kyber"
  awk '{for(i=1;i<=NF;i++) if($i ~ /^\[/){gsub(/[\[\]]/,"",$i); print $i; exit}}' 2>/dev/null
}

capture_orig_once() {
  [ -f "$ORIG_ONCE_FLAG" ] && return 0
  # record schedutil knobs
  for p in /sys/devices/system/cpu/cpufreq/policy*/schedutil; do
    [ -d "$p" ] || continue
    record_default "$p/up_rate_limit_us"
    record_default "$p/down_rate_limit_us"
    record_default "$p/iowait_boost_enable"
  done
  # cpu_boost knobs
  record_default /sys/module/cpu_boost/parameters/input_boost_enabled
  record_default /sys/module/cpu_boost/parameters/boost_ms
  record_default /sys/module/cpu_boost/parameters/input_boost_freq
  # sysctls
  record_default /proc/sys/vm/swappiness
  # scheduler current per block device
  for q in /sys/block/*/queue/scheduler; do
    [ -r "$q" ] || continue
    cur="$(cat "$q" 2>/dev/null | _sched_cur)"
    [ -n "$cur" ] && printf '%s=%s\n' "$q" "$cur" >> "$ORIG_DB" 2>/dev/null || true
  done
  echo 1 > "$ORIG_ONCE_FLAG" 2>/dev/null || true
  return 0
}

restore_orig() {
  # restore recorded defaults (best-effort)
  [ -f "$ORIG_DB" ] || return 0
  while IFS='=' read -r p v; do
    [ -n "$p" ] || continue
    # skip comments
    case "$p" in \#*) continue;; esac
    # restore if node exists
    [ -e "$p" ] || continue
    write_node "$p" "$v" || true
  done < "$ORIG_DB"
  return 0
}


# ---- Formatting helpers ----
is_uint() { case "${1-}" in (""|*[!0-9]*) return 1;; (*) return 0;; esac; }

fmt_bytes_gb() {
  # Convert bytes -> human GB/MB string for display. Accepts "orig"/"auto".
  v="${1-}"
  case "$v" in
    "" ) echo "?" ; return 0 ;;
    orig|auto ) echo "$v" ; return 0 ;;
  esac
  # accept strings like "12884901888B"
  case "$v" in
    *[Bb]) vv="${v%[Bb]}"; is_uint "$vv" && v="$vv" ;;
  esac
  if ! is_uint "$v"; then
    echo "$v"
    return 0
  fi
  b="$v"
  [ "$b" = "0" ] && { echo "0B"; return 0; }

  # Use awk to avoid 32-bit overflow on some Android/toybox shells.
  if have awk; then
    awk -v b="$b" 'BEGIN{
      gib=1073741824; mib=1048576;
      if (b>=gib) { printf "%.0fGB", b/gib; }
      else if (b>=mib) { printf "%.0fMB", b/mib; }
      else { printf "%dB", b; }
    }'
    return 0
  fi

  # Fallback (may overflow on some shells, but better than nothing)
  gib=$((1024*1024*1024))
  mib=$((1024*1024))
  if [ "$b" -ge "$gib" ] 2>/dev/null; then
    g=$(( (b + gib/2) / gib ))
    echo "${g}GB"
  elif [ "$b" -ge "$mib" ] 2>/dev/null; then
    m=$(( (b + mib/2) / mib ))
    echo "${m}MB"
  else
    echo "${b}B"
  fi
}


fmt_zram_size_desc() {
  # Pretty size for module description.
  # Accepts: orig/keep/current/auto, numeric bytes, or strings like "12884901888B".
  v="${1-}"
  case "$v" in
    "" ) echo "keep"; return 0 ;;
    orig|keep|current ) echo "keep"; return 0 ;;
    auto ) echo "auto"; return 0 ;;
  esac

  # strip trailing non-digits
  n="${v%%[!0-9]*}"
  [ -z "$n" ] && n="$(echo "$v" | tr -cd '0-9' 2>/dev/null)"
  [ -z "$n" ] && { echo "$v"; return 0; }

  [ "$n" = "0" ] && { echo "keep"; return 0; }

  # Exact known sizes (GiB) first
  case "$n" in
    8589934592) echo "8GB"; return 0 ;;
    12884901888) echo "12GB"; return 0 ;;
    17179869184) echo "16GB"; return 0 ;;
    25769803776) echo "24GB"; return 0 ;;
  esac

  # If awk exists, bucketize safely (avoids 32-bit test overflow on some shells)
  if have awk; then
    g="$(awk -v b="$n" 'BEGIN{ if (b<=0) {print 0; exit} printf "%.0f", (b/1073741824) }' 2>/dev/null)"
    case "$g" in
      ""|*[!0-9]*) echo "${n}B"; return 0 ;;
      0) echo "keep"; return 0 ;;
    esac

    # Bucket to nearest of 8/12/16/24 (small ints -> safe)
    best=8; bestd=999
    for cand in 8 12 16 24; do
      d=$(( g>cand ? g-cand : cand-g ))
      [ "$d" -lt "$bestd" ] && { best="$cand"; bestd="$d"; }
    done
    echo "${best}GB"
    return 0
  fi

  # Fallback: if shell can't math large numbers, show bytes
  echo "${n}B"
  return 0
}

# ---- ZRAM control ----
# NOTE: apply_zram_mode_early() is defined once, below (after zram_apply).
# A previous duplicate definition here was removed in v0.6.1.
zram_pick_supported() {
  want="$1"
  [ -r /sys/block/zram0/comp_algorithm ] || return 1
  list="$(zram_algo_list | tr -d '[]' 2>/dev/null)"
  [ -n "$list" ] || return 1

  # exact requested first
  if [ -n "$want" ] && [ "$want" != "system" ] && echo "$list" | grep -qw "$want" 2>/dev/null; then
    echo "$want"; return 0
  fi

  # daily-driver safe fallback order: fastest/lowest overhead first
  for a in lz4 lzo-rle lzo zstd 842; do
    echo "$list" | grep -qw "$a" 2>/dev/null && { echo "$a"; return 0; }
  done

  # last fallback: current algo
  cur="$(zram_cur_algo 2>/dev/null)"
  [ -n "$cur" ] && [ "$cur" != "n/a" ] && { echo "$cur"; return 0; }
  return 1
}

zram_resolve_size() {
  size_in="${1:-orig}"
  case "$size_in" in
    orig|keep|current|"")
      size="$(zram_get_orig orig_size 2>/dev/null)"
      [ -n "$size" ] || size="$(zram_disksize 2>/dev/null)"
      echo "$size"; return 0
      ;;
    auto)
      mt="$(awk '/MemTotal/ {print $2}' /proc/meminfo 2>/dev/null)"
      if [ -n "$mt" ] && [ "$mt" -gt 0 ] 2>/dev/null; then
        # awk: mt*1024 exceeds 32-bit shell arithmetic on 8 GB+ phones
        awk -v k="$mt" 'BEGIN{printf "%.0f", k*1024*75/100}'
      else
        zram_disksize 2>/dev/null
      fi
      return 0
      ;;
    *)
      echo "$size_in"; return 0
      ;;
  esac
}

# zram_apply <algo> <size> <driver-ignored> <force>
# OP13 builds (v112/v115+) load ZRAM as the stock module (zram.ko from the
# firmware), exactly like stock GKI; it is driven through sysfs.
zram_apply() {
  algo_in="${1:-system}"
  size_in="${2:-orig}"
  _driver_ignored="${3:-sysfs}"
  force="${4:-1}"

  [ -e /sys/block/zram0 ] || { log "ZRAM: not present"; return 0; }
  zram_capture_orig || true

  if [ "$algo_in" = "system" ] || [ -z "$algo_in" ]; then
    target="$(zram_get_orig orig_algo 2>/dev/null)"
    [ -n "$target" ] || target="$(zram_cur_algo 2>/dev/null)"
  else
    target="$algo_in"
  fi

  if [ -n "$target" ] && [ "$target" != "n/a" ]; then
    if ! zram_algo_list | grep -qw "$target" 2>/dev/null; then
      if [ "$force" = "1" ] || [ "$force" = "true" ] || [ "$force" = "On" ]; then
        fallback="$(zram_pick_supported "$target" 2>/dev/null)"
        [ -n "$fallback" ] || { log "ZRAM: no supported compressor found"; return 1; }
        log "ZRAM: requested '$target' unsupported; force fallback '$fallback'"
        target="$fallback"
      else
        log "ZRAM: target algo '$target' not supported by kernel"
        return 1
      fi
    fi
  fi

  size="$(zram_resolve_size "$size_in")"
  dev="$(zram_swapdev)"
  [ -n "$dev" ] || { log "ZRAM: swap dev not found"; return 1; }

  # v2.14.0 BOOT POLICY (fixes "Swap state: inactive").
  # Since ZRAM became a module again (v112/v115), ColorOS sets ZRAM and its
  # hybridswap / RAM Expansion layer up itself during boot. The module used to
  # initialise zram0 first, at post-fs-data; ColorOS's own setup then found the
  # device already configured, and the phone ended up with NO active swap.
  #  - early stage (post-fs-data): only choose the compressor, and only while
  #    zram0 is still unconfigured. ColorOS then builds swap with it.
  #  - boot (service): if swap is already up with the right compressor, leave
  #    it exactly as ColorOS sized it. If it is not up, set it up ourselves.
  #  - a tap in the WebUI (no stage flag) still applies algorithm AND size.
  case "${OX_ZRAM_STAGE:-}" in
    early)
      if [ "$(zram_disksize 2>/dev/null)" = "0" ] && [ -n "$target" ] && [ "$target" != "n/a" ]; then
        echo "$target" > /sys/block/zram0/comp_algorithm 2>/dev/null
        log "ZRAM: early: compressor preset to $(zram_cur_algo); ColorOS builds swap"
      else
        log "ZRAM: early: zram0 already configured; left alone"
      fi
      return 0 ;;
  esac
  if [ "${OX_BOOT:-0}" = "1" ]; then
    if zram_swapon; then
      _cur_a="$(zram_cur_algo 2>/dev/null)"
      if [ -z "$target" ] || [ "$target" = "n/a" ] || [ "$_cur_a" = "$target" ]; then
        log "ZRAM: boot: swap active ($_cur_a, $(zram_disksize) bytes); already as requested, no reset"
        return 0
      fi
      log "ZRAM: boot: system swap uses $_cur_a; switching to $target (needs one reset)"
    elif [ "${OX_ZRAM_STAGE:-}" != "watchdog" ]; then
      # ColorOS may still be building swap; racing it is what broke swap before.
      # The service.sh watchdog sets swap up a minute later if it never appears.
      log "ZRAM: boot: swap not up yet; leaving it to the system (watchdog checks later)"
      return 0
    fi
  fi

  # Skip the reset when ZRAM already runs the requested compressor at the
  # requested size: a reset means swapoff, which forces every compressed page
  # back into RAM -- slow and battery-hungry once the phone has booted.
  if zram_swapon; then
    _cur_a="$(zram_cur_algo 2>/dev/null)"; _cur_s="$(zram_disksize 2>/dev/null)"
    # the kernel stores disksize page-aligned, so compare aligned values
    _want_s=""; is_uint "$size" && _want_s="$(awk -v b="$size" 'BEGIN{printf "%.0f", int((b+4095)/4096)*4096}')"
    if { [ -z "$target" ] || [ "$target" = "n/a" ] || [ "$_cur_a" = "$target" ]; } \
       && { [ -z "$_want_s" ] || [ "$_want_s" = "0" ] || [ "$_cur_s" = "$_want_s" ]; }; then
      log "ZRAM: already ${_cur_a:-?}/${_cur_s:-?}; no reset needed"
      return 0
    fi
  fi

  if zram_swapon; then
    run_swapoff "$dev" >/dev/null 2>&1 || { log "ZRAM: swapoff failed; cannot safely change active zram now"; return 1; }
  fi

  echo 1 > /sys/block/zram0/reset 2>/dev/null || true
  echo 0 > /sys/block/zram0/disksize 2>/dev/null || true

  if [ -n "$target" ] && [ "$target" != "n/a" ]; then
    echo "$target" > /sys/block/zram0/comp_algorithm 2>/dev/null || true
  fi

  # no usable size (e.g. "keep current" on a reset device): fall back to 75% RAM
  if [ -z "$size" ] || [ "$size" = "0" ]; then size="$(zram_resolve_size auto)"; fi
  _err=""
  if [ -n "$size" ] && [ "$size" != "0" ]; then
    echo "$size" > /sys/block/zram0/disksize 2>/dev/null || _err="disksize write refused; "
    _o="$(run_mkswap "$dev" 2>&1)" || _err="${_err}mkswap: $(echo "$_o" | tail -1); "
    _o="$(run_swapon "$dev" 32767 2>&1)" || _err="${_err}swapon: $(echo "$_o" | tail -1); "
  fi

  actual="$(zram_cur_algo 2>/dev/null)"
  actual_size="$(zram_disksize 2>/dev/null)"
  # v2.14.0: report what really happened. The old line said "applied" even when
  # swap never came on.
  if zram_swapon; then
    log "ZRAM: applied requested=${algo_in:-system} actual=${actual:-unknown} size=${actual_size:-$size} swap=ON"
    return 0
  fi
  log "ZRAM: FAILED swap is OFF after apply (alg=${actual:-?} size=${actual_size:-?}) ${_err}"
  return 1
}

apply_zram_mode_early() {
  # $1, when given and non-empty, is the resolved algorithm to apply
  # (e.g. "system" when the ZRAM on/off switch is OFF, or "lz4"/"zstd"/...).
  # This MUST take precedence over the stored zram_alg so that turning ZRAM
  # off genuinely reverts to the stock compressor instead of re-applying lz4.
  arg_alg="${1:-}"
  size="$(cfg_get zram_size "")"
  force="$(cfg_get zram_force "1")"

  if [ -n "$arg_alg" ]; then
    alg="$arg_alg"
  else
    alg="$(cfg_get zram_alg "")"
    [ -z "$alg" ] && alg="system"
  fi
  [ -z "$size" ] && size="orig"

  zram_apply "$alg" "$size" "sysfs" "$force"
}

# ======================================================================
# v0.6.0 additions: OnePlus RAM expansion restore + explicit ZRAM on/off
# v0.6.1 fixes: ZRAM on/off switch now genuinely reverts to the stock
#   compressor (apply_zram_mode_early honours an explicit algorithm arg),
#   removed the duplicate apply_zram_mode_early definition.
# ======================================================================

# Restore OnePlus/OPPO RAM Expansion (extended RAM) under root.
# Root makes ColorOS flip persist.sys.oplus.nandswap.condition to false and
# tear down the extra swap. Re-assert it so the "+NN GB" comes back.
# Gated by config key ram_expand (default 1). Safe no-op if disabled.
ram_expand_apply() {
  want="$(cfg_get ram_expand 1)"
  case "$want" in
    0|false|False|Off|off|no|No)
      log "RAMEXPAND: disabled by config; leaving system default"
      return 0
      ;;
  esac

  if have resetprop; then
    resetprop persist.sys.oplus.nandswap.condition true 2>/dev/null || true
  else
    setprop persist.sys.oplus.nandswap.condition true 2>/dev/null || true
  fi

  for n in /sys/block/zram0/hybridswap_dev_life /sys/block/zram*/hybridswap_dev_life; do
    [ -e "$n" ] && echo 1 > "$n" 2>/dev/null || true
  done

  log "RAMEXPAND: nandswap.condition=$(getprop persist.sys.oplus.nandswap.condition 2>/dev/null)"
  return 0
}

ram_expand_state() {
  c="$(getprop persist.sys.oplus.nandswap.condition 2>/dev/null)"
  want="$(cfg_get ram_expand 1)"
  case "$want" in 0|false|False|Off|off|no|No) echo "off (system default)"; return 0;; esac
  case "$c" in true) echo "on (nandswap=true)";; *) echo "pending (nandswap=${c:-unset})";; esac
}

# Resolve the effective ZRAM algorithm honouring the on/off switch.
# zram_enable=0 -> revert to the stock/system compressor (safe; keeps swap).
# zram_enable=1 -> use the configured zram_alg (default lz4 => "true LZ4").
zram_effective_alg() {
  zen="$(cfg_get zram_enable 1)"
  case "$zen" in
    0|false|False|Off|off|no|No) echo "system"; return 0 ;;
  esac
  a="$(cfg_get zram_alg "lz4")"
  [ -n "$a" ] && echo "$a" || echo "lz4"
}

zram_enable_state() {
  zen="$(cfg_get zram_enable 1)"
  case "$zen" in
    0|false|False|Off|off|no|No) echo "off (stock compressor)";;
    *) echo "on ($(cfg_get zram_alg lz4))";;
  esac
}

# ---- v2.15.0: structured output ------------------------------------------------
# Every report is written through these helpers. With OX_UI=1 (the WebUI) they
# emit tab-separated records that the page draws as cards, tiles, meters and
# chips; without it (adb / action button / diagnostics) they print plain text.
#   ui_sec   <title> [subtitle]            start a card
#   ui_tile  <label> <value> [sub] [tone]  big number at the top of a card
#   ui_row   <label> <value> [tone]        label / value line
#   ui_bar   <label> <percent> [text] [tone]  meter
#   ui_chips <label> <space separated items> [tone]
#   ui_note  <text> [tone]                 sentence (tip, warning, verdict)
# tone: ok | warn | bad | info | (empty)
_uic() { printf '%s' "$*" | tr '\t\r\n' '   '; }
ui_on() { [ "${OX_UI:-0}" = "1" ]; }
ui_sec() {
  if ui_on; then printf 'S\t%s\t%s\n' "$(_uic "$1")" "$(_uic "${2:-}")"; return; fi
  [ -n "${_OX_UI_SEEN:-}" ] && echo; _OX_UI_SEEN=1
  echo "$1"
}
_ui_mark() { case "$1" in bad) printf '  [!]';; warn) printf '  [?]';; esac; }
ui_row() {
  if ui_on; then printf 'R\t%s\t%s\t%s\n' "$(_uic "$1")" "$(_uic "$2")" "${3:-}"; return; fi
  printf '  %-17s: %s%s\n' "$1" "$2" "$(_ui_mark "${3:-}")"
}
ui_tile() {
  if ui_on; then printf 'T\t%s\t%s\t%s\t%s\n' "$(_uic "$1")" "$(_uic "$2")" "$(_uic "${3:-}")" "${4:-}"; return; fi
  if [ -n "${3:-}" ]; then printf '  %-17s: %s (%s)%s\n' "$1" "$2" "$3" "$(_ui_mark "${4:-}")"
  else printf '  %-17s: %s%s\n' "$1" "$2" "$(_ui_mark "${4:-}")"; fi
}
ui_bar() {
  if ui_on; then printf 'B\t%s\t%s\t%s\t%s\n' "$(_uic "$1")" "${2:-0}" "$(_uic "${3:-}")" "${4:-}"; return; fi
  printf '  %-17s: %s (%s%%)\n' "$1" "${3:-}" "${2:-0}"
}
ui_chips() {
  if ui_on; then printf 'C\t%s\t%s\t%s\n' "$(_uic "$1")" "$(_uic "$2")" "${3:-}"; return; fi
  printf '  %-17s: %s\n' "$1" "$(echo "$2" | sed 's/  */, /g; s/^, //; s/, $//')"
}
ui_note() {
  if ui_on; then printf 'N\t%s\t%s\n' "$(_uic "$1")" "${2:-}"; return; fi
  case "${2:-}" in bad) echo "  !! $1";; warn) echo "  ! $1";; *) echo "  - $1";; esac
}
# tone helpers
tone_temp() { t="${1%%.*}"; [ -z "$t" ] && return; if [ "$t" -ge "${3:-45}" ] 2>/dev/null; then echo bad; elif [ "$t" -ge "${2:-40}" ] 2>/dev/null; then echo warn; else echo ok; fi; }
tone_onoff() { case "$1" in on|1|true|enabled|active*|ACTIVE*|yes|Enforcing|green) echo ok;; off|0|false|disabled|inactive|no) echo "${2:-warn}";; *) echo "";; esac; }

# v2.10.0: SUSFS privacy engine (sus_path / sus_map / avc spoof / uname spoof /
# cmdline spoof / mount hiding). Sourced last so it can use MODDIR, STATE_DIR,
# log(), cfg_get/cfg_set and susfs_hide_mounts_apply defined above.
if [ -f "$MODDIR/ox/privacy.sh" ]; then
  . "$MODDIR/ox/privacy.sh"
elif [ -f "${0%/*}/privacy.sh" ]; then
  . "${0%/*}/privacy.sh"
fi

# v2.11.0: integrity-stack integration (cooperates with TrickyStore/PIF/keybox).
# Sourced after privacy.sh so it can call priv_on/susfs_tool/privacy_apply_all.
if [ -f "$MODDIR/ox/integrity.sh" ]; then
  . "$MODDIR/ox/integrity.sh"
elif [ -f "${0%/*}/integrity.sh" ]; then
  . "${0%/*}/integrity.sh"
fi

# v2.12.0: attestation preflight / over-hiding detector. Read-only.
if [ -f "$MODDIR/ox/preflight.sh" ]; then
  . "$MODDIR/ox/preflight.sh"
elif [ -f "${0%/*}/preflight.sh" ]; then
  . "${0%/*}/preflight.sh"
fi

# v2.13.0: SOTER key fixer (integrated from the standalone Soter Key Fixer, with
# service auto-detection). Read-only until you enable soter_boot_fix or tap fix.
if [ -f "$MODDIR/ox/soter.sh" ]; then
  . "$MODDIR/ox/soter.sh"
elif [ -f "${0%/*}/soter.sh" ]; then
  . "${0%/*}/soter.sh"
fi

# v2.14.0: app optimisation (speed-profile dexopt) with OTA/kernel-change hints.
if [ -f "$MODDIR/ox/dexopt.sh" ]; then
  . "$MODDIR/ox/dexopt.sh"
elif [ -f "${0%/*}/dexopt.sh" ]; then
  . "${0%/*}/dexopt.sh"
fi

# v2.20.0: Kernel Engine build stamp. Read-only.
if [ -f "$MODDIR/ox/stamp.sh" ]; then
  . "$MODDIR/ox/stamp.sh"
elif [ -f "${0%/*}/stamp.sh" ]; then
  . "${0%/*}/stamp.sh"
fi
# v2.19.0: health check and vendor symbol list. Read-only.
if [ -f "$MODDIR/ox/health.sh" ]; then
  . "$MODDIR/ox/health.sh"
elif [ -f "${0%/*}/health.sh" ]; then
  . "${0%/*}/health.sh"
fi
# v2.21.0: developer mode. Uses health.sh and stamp.sh.
if [ -f "$MODDIR/ox/devmode.sh" ]; then
  . "$MODDIR/ox/devmode.sh"
elif [ -f "${0%/*}/devmode.sh" ]; then
  . "${0%/*}/devmode.sh"
fi
