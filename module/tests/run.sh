#!/bin/sh
# Runs module functions against a fake sysfs. No phone needed: sh module/tests/run.sh
cd "$(dirname "$0")/.." || exit 1
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/state" "$T/ps/battery" "$T/mod"; cp -r ox "$T/mod/"
sed "s#^STATE_DIR=.*#STATE_DIR=$T/state#; s#^MODDIR=.*#MODDIR=$T/mod#; s#/sys/class/power_supply#$T/ps#g; s#/sys/class/oplus_chg#$T/none#g" ox/common.sh > "$T/common.sh"
. "$T/common.sh"
fail=0
is() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: got '$2', want '$3'"; fail=1; fi; }

N="$T/ps/battery"
echo 0 > "$N/charge_disable"
charge_apply_mode normal; is "normal keeps charging on (charge_disable)" "$(cat "$N/charge_disable")" 0
charge_apply_mode pause;  is "pause stops charging (charge_disable)" "$(cat "$N/charge_disable")" 1
rm "$N/charge_disable"; echo 0 > "$N/charging_enabled"
charge_apply_mode normal; is "normal keeps charging on (charging_enabled)" "$(cat "$N/charging_enabled")" 1

printf 'a.b.c\nd.e.f\n' > "$TARGET_APPS_FILE"
integ_remove_target a.b.c >/dev/null; is "remove one target" "$(cat "$TARGET_APPS_FILE")" d.e.f
integ_remove_target d.e.f >/dev/null; is "remove the last target" "$(cat "$TARGET_APPS_FILE")" ""

is "11 GiB" "$(fmt_bytes_gb 11811160064)" 11GB
is "12 GiB" "$(fmt_bytes_gb 12884901888)" 12GB
is "15.3 GiB" "$(fmt_bytes_gb 16428249907)" 15GB

# ---- health check, against a fake phone ----
PROC="$T/proc"; SYS="$T/sys"; mkdir -p "$PROC/sys/kernel/random" "$SYS/fs/pstore"
REASON=reboot,userrequested; REL=6.6.118-android15-8-gc4127a25dcf3-ab15863337-4k; DMESG=""
uname() { case "$1" in -r) echo "$REL" ;; -v) echo "#1 SMP PREEMPT test" ;; esac; }
getprop() { case "$1" in sys.boot.reason) echo "$REASON" ;; ro.build.display.id) echo "CPH2653_17.0.1.202(EX01)" ;; esac; }
getenforce() { echo Enforcing; }
dmesg() { printf '%s\n' "$DMESG"; }
root_impl() { echo bakasu; }; susfs_state() { echo "active (v2.4.0)"; }; kcfg_prepare() { return 0; }
kcfg_has() { [ "$1" = CONFIG_BBG ]; }; det_iosched_runtime() { echo "adios (sda)"; }; fmt_uptime() { echo 1h; }; zram_cur_algo() { echo lz4; }
echo "/dev/block/zram0 partition 100 0 -2" > "$PROC/swaps"; echo "oplus_bsp_zram_opt 1 0 - Live" > "$PROC/modules"
boot() { echo "$1" > "$PROC/sys/kernel/random/boot_id"; REASON="$2"; health_note_boot; }
has() { if health_check | grep -qF "$2"; then echo "ok   $1"; else echo "FAIL $1"; health_check; fail=1; fi; }

boot b1 reboot,userrequested; boot b1 reboot,userrequested; boot b2 reboot,bootloader
is "each boot recorded once" "$(grep -c . "$HEALTH_LOG")" 2
has "healthy phone" "all checks passed"
DMESG='[    1.2] oplus_bsp_zram_opt: Unknown symbol __tracepoint_android_vh_mm_get_zone_mark (err -2)'
has "missing vendor symbol is reported" "oplus_bsp_zram_opt:__tracepoint_android_vh_mm_get_zone_mark"
DMESG=""; boot b3 kernel_panic,bug
has "crash restart is counted" "Crash restarts   : 1  [!]"
REL="$REL+"; has "plus sign in uname is flagged" "has a +"; REL="${REL%+}"
echo "Filename" > "$PROC/swaps"; has "swap off is flagged" "ZRAM swap        : off  [!]"

# vendor symbols: needed by a module, minus what other modules provide
mkdir -p "$T/ko" "$T/dl"; : > "$T/ko/a.ko"; : > "$T/ko/b.ko"
cat > "$T/toybox" <<'TB'
#!/bin/sh
[ "$2" = --help ] && exit 0
case "$3" in
*a.ko) echo '     5: 0000000000000000     0 NOTYPE  GLOBAL DEFAULT  UND kmalloc'; echo '     6: 0000000000000000     0 NOTYPE  GLOBAL DEFAULT  UND from_b' ;;
*b.ko) echo '     5: 0000000000000010    20 FUNC    GLOBAL DEFAULT    2 from_b' ;; esac
TB
chmod +x "$T/toybox"; _ox_tb() { echo "$T/toybox"; }; VSYM_DIRS="$T/ko"; VSYM_OUT="$T/dl"
vendor_symbols_save >/dev/null
is "vendor symbol list" "$(cat "$T/dl"/vendor-symbols-*.txt)" kmalloc
exit "$fail"
