#!/system/bin/sh
# X1 Kernel Manager - post-fs-data
. /data/adb/modules/ox_op13_kernel_manager/ox/common.sh 2>/dev/null || exit 0

cfg_clear_temp || true

# v2.21.0: developer mode recorder, early, because the first warnings of a boot
# are gone from the kernel log minutes later. Only if you turned it on.
command -v dev_start >/dev/null 2>&1 && dev_start

# Refresh kernel config cache each boot
rm -f /data/adb/ox_kernel_manager/kconfig.cache /data/adb/ox_kernel_manager/kconfig.src 2>/dev/null || true

# Apply requested ZRAM algo early if needed (safest early)
# v2.14.0: early stage only presets the compressor (see zram_apply boot policy).
OX_ZRAM_STAGE=early sh /data/adb/modules/ox_op13_kernel_manager/ox/oxkm.sh zram-early >/dev/null 2>&1 || true

# Apply charge mode early (best-effort)
cmode="$(cfg_get charge_mode "normal")"
charge_apply_mode "$cmode" >/dev/null 2>&1 || true

# v2.10.0: apply the process-wide privacy spoofs EARLY, before zygote caches
# them. uname and bootconfig are global (all processes) so applying them here is
# more effective than waiting for boot-completed. Path/map/mount hiding still
# runs from boot-completed (needs module overlays mounted). No-op when disabled
# or when ksu_susfs is missing.
# v2.11.1: one-time repair of v2.11.0 side effects (duplicated TrickyStore
# target lines, sync/cmdline defaults). No-op after it has run once.
command -v integ_migrate_v2111 >/dev/null 2>&1 && integ_migrate_v2111 >/dev/null 2>&1

# v2.14.0: mount hiding is NO LONGER switched on here. SUSFS v2.4.0 keeps it off
# by default on purpose: zygisk (ZygiskNext / ReZygisk) reads the root mounts
# while zygote starts, and hiding them this early can break it. boot-completed.sh
# turns it on once zygote is up, which still hides the mounts from every app.
if command -v priv_on >/dev/null 2>&1 && priv_on privacy_enable 1; then
  priv_apply_uname   >/dev/null 2>&1 || true
  priv_apply_cmdline >/dev/null 2>&1 || true
fi
