#!/system/bin/sh
# X1 Kernel Manager action button
# v2.14.0

MODDIR="/data/adb/modules/ox_op13_kernel_manager"
OXKM="$MODDIR/ox/oxkm.sh"

hr() { echo "-----------------------------------------------"; }
run_ox() { sh "$OXKM" "$@"; }

case "${1-}" in
  status)
    run_ox status
    exit $?
    ;;
  battery|balanced|performance|gaming)
    run_ox set profile "$1" >/dev/null 2>&1 || true
    run_ox apply
    exit $?
    ;;
  zram-lz4)
    run_ox set zram_enable 1 >/dev/null 2>&1 || true
    run_ox set zram_alg lz4 >/dev/null 2>&1 || true
    run_ox set zram_force 1 >/dev/null 2>&1 || true
    run_ox zram-apply
    exit $?
    ;;
  zram-on)
    run_ox zram-on
    exit $?
    ;;
  zram-off)
    run_ox zram-off
    exit $?
    ;;
  ram-expand|ramexpand)
    echo "Restoring OnePlus RAM Expansion (nandswap)..."
    run_ox set ram_expand 1 >/dev/null 2>&1 || true
    run_ox ram-expand; rc=$?
    echo "Done. Reboot if RAM does not show expanded yet."
    exit $rc
    ;;
  dexopt|optimise|optimize)
    run_ox dexopt-start
    echo "Speed-profile app optimisation started in the background."
    echo "Progress: open the WebUI (System tab), or run: oxkm.sh dexopt-status"
    exit 0
    ;;
  cycle-profile|cycle|"")
    echo "X1 Kernel Manager"
    hr
    echo "Cycling profile and applying live tweaks..."
    run_ox cycle
    echo
    echo "Current status:"
    run_ox live
    exit $?
    ;;
  *)
    echo "Usage: action.sh [status|battery|balanced|performance|gaming|cycle|zram-lz4|zram-on|zram-off|ram-expand|dexopt]"
    exit 2
    ;;
esac
