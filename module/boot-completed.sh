#!/system/bin/sh
# X1 Kernel Manager - boot-completed hook
#
# v2.7.0 TIMING FIX.
# mount_hide_apply() must run LATE. service.sh executes before the module
# overlays are mounted, so /proc/1/mountinfo contains no KSU/module entries yet
# and there is nothing to register -- which is why registering from service.sh
# silently did nothing while sidex15's module worked.
#
# Verified against sidex15's susfs module v1.5.2:
#   service.sh        -> 0 umount calls
#   boot-completed.sh -> 12 umount calls
# It does all of its umount work here, for exactly this reason.
#
# KernelSU/SukiSU run boot-completed.sh after sys.boot_completed, by which point
# every module mount exists.

# absolute path, matching service.sh ($0 is unreliable for KSU hooks)
. /data/adb/modules/ox_op13_kernel_manager/ox/common.sh 2>/dev/null || exit 0

# v2.14.0: note OS / kernel changes for the app-optimisation suggestion. Two
# getprops and a file compare; it never starts work unless you enabled auto-run.
command -v dexopt_boot_check >/dev/null 2>&1 && dexopt_boot_check >/dev/null 2>&1

# v2.19.0: one line per boot, so the health check can spot crash restarts.
command -v health_note_boot >/dev/null 2>&1 && health_note_boot >/dev/null 2>&1

# Give late-mounting modules a moment to settle before enumerating.
sleep 5

case "$(cfg_get mount_hide 1)" in
  1|true|True|on|On|yes|Yes)
    # v2.8.0: hiding the mounts from the process mount table is the step that
    # actually clears the detector finding; per-app umount alone does not.
    # v2.14.0: the privacy engine below already turns on SUSFS mount hiding when
    # privacy is on; only do it here when the engine will not, so the kernel
    # call is made once per boot instead of twice.
    if priv_on privacy_enable 1 && priv_on privacy_hide_mounts 1; then
      hide_out="  (applied by the privacy engine below)"
    else
      hide_out="$(susfs_hide_mounts_apply 2>&1)"
    fi
    out="$(mount_hide_apply 2>&1)"
    out="$out
-- susfs mount hiding --
$hide_out"
    log "BOOTCOMPLETED: $out"
    # keep a copy so the WebUI/diagnostic can show what actually happened
    {
      echo "boot-completed run: $(date 2>/dev/null)"
      echo "$out"
      echo "-- mounts seen at boot-completed --"
      mount_hide_report 2>/dev/null
    } > "$STATE_DIR/mount-hide.txt" 2>/dev/null
    ;;
  *)
    log "BOOTCOMPLETED: mount_hide disabled by config"
    ;;
esac

# v2.10.0: SUSFS privacy engine. Runs LATE for the same reason mount hiding does
# -- path/map hiding needs the module overlays mounted, which is only guaranteed
# by boot-completed. privacy_apply_all is a no-op when privacy_enable=0.
if command -v privacy_apply_all >/dev/null 2>&1; then
  priv_out="$(privacy_apply_all 2>&1)"
  log "BOOTCOMPLETED-PRIVACY: $priv_out"
  {
    echo "privacy run: $(date 2>/dev/null)"
    echo "$priv_out"
  } > "$STATE_DIR/privacy.txt" 2>/dev/null
fi

# v2.11.0: integrity-stack coordination (sync TrickyStore targets, report). Runs
# after privacy so SUSFS hiding is already applied. Gated by integ_enable.
if command -v integ_apply_all >/dev/null 2>&1; then
  case "$(cfg_get integ_enable 1)" in
    1|true|True|on|On|yes|Yes)
      integ_out="$(integ_apply_all 2>&1)"
      log "BOOTCOMPLETED-INTEG: $integ_out"
      { echo "integrity run: $(date 2>/dev/null)"; echo "$integ_out"; } > "$STATE_DIR/integrity.txt" 2>/dev/null
      ;;
  esac
fi

exit 0
