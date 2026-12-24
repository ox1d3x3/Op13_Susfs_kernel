#!/system/bin/sh
# X1 Kernel Manager - service (after boot)
. /data/adb/modules/ox_op13_kernel_manager/ox/common.sh 2>/dev/null || exit 0

# v2.18.1: SOTER key fixer starts first, as its own process. It waits for
# boot_completed and then runs the original module's 5-minute loop at once
# (it used to start only after ZRAM/RAM-expansion setup, ~70 s later).
# v2.21.0: developer mode recorder (only if you turned it on).
command -v dev_start >/dev/null 2>&1 && dev_start

command -v soter_boot_loop >/dev/null 2>&1 && soter_boot_loop

# Apply profile tweaks, ZRAM and (best-effort) RAM expansion via the engine.
# OX_BOOT=1 skips work only the WebUI needs (status snapshot).
OX_BOOT=1 sh /data/adb/modules/ox_op13_kernel_manager/ox/oxkm.sh apply >/dev/null 2>&1 || true

# Re-assert OnePlus RAM expansion AFTER ColorOS has fully booted, because it
# disables nandswap under root partway through boot. This is the reliable point.
# v2.14.0: poll every 3 s (was 2 s) and give up after 5 minutes instead of
# looping forever if boot never completes.
_i=0
until [ "$(getprop sys.boot_completed)" = "1" ] || [ $_i -ge 100 ]; do sleep 3; _i=$((_i+1)); done
sleep 6
ram_expand_apply >/dev/null 2>&1 || true

# v2.14.0: swap watchdog, once. If nothing has brought ZRAM swap up a minute
# after boot (or something turned it off), set it up ourselves and log why.
sleep 60
if ! zram_swapon; then
  log "ZRAM: swap inactive 60 s after boot; enabling it"
  OX_BOOT=1 OX_ZRAM_STAGE=watchdog apply_zram_mode_early "$(zram_effective_alg)" >/dev/null 2>&1 || true
fi


