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

# ---- developer mode ----
HERE="$PWD/tests"; OX_UI=0; BC=1
getprop() { case "$1" in sys.boot.reason) echo "$REASON" ;; sys.boot_completed) echo "$BC" ;; ro.serialno) echo AB12CD34 ;; ro.build.display.id) echo "CPH2653_17.0.1.202(EX01)" ;; esac; }
root_impl_name() { echo BakaSU; }; susfs_capabilities() { :; }; stamp_read() { echo read=1; }
ps() { :; }; mkdir -p "$SYS/class/power_supply/battery" "$SYS/power/suspend_stats"
echo 80 > "$SYS/class/power_supply/battery/capacity"; echo Discharging > "$SYS/class/power_supply/battery/status"
echo "1 1" > "$PROC/uptime"; echo "1 1 1" > "$PROC/loadavg"; echo "MemTotal: 1 kB" > "$PROC/meminfo"
DMF="$HERE/dmesg-slub.txt"; dmesg() { cat "$DMF"; }
EV="$DEV_DIR/now/events"; TR="$DEV_DIR/now/traces"
dev_scan
is "both problems found, binder_debug ignored" "$(grep -c . "$EV")" 2
is "the driver behind the warning is named" "$(grep -c 'mm/slub.c:2136.*|oplus_bsp_schedinfo$' "$EV")" 1
is "trace kept" "$(grep -c 'insert_hot_thread' "$TR")" 1
is "module list left out" "$(grep -c 'qcrypto_msm_dlkm\|Modules linked' "$TR")" 0
dev_scan; is "same log is not counted twice" "$(grep -c . "$EV")" 2
dev_count "$EV"; is "OnePlus warning counted as known" "$_ev_known $_ev_krn" "1 1"
rm -rf "$DEV_DIR/now"; ( dev_scan & dev_scan & wait ); is "two looks at once count once" "$(grep -c . "$EV")" 2
is "no lock left behind" "$(ls -d "$DEV_DIR/busy" 2>/dev/null)" ""
echo b9 > "$PROC/sys/kernel/random/boot_id"; dev_scan; is "counted again after a restart" "$(grep -c . "$EV")" 4
echo b10 > "$PROC/sys/kernel/random/boot_id"; dev_scan; is "trace text kept only twice" "$(grep -c 'insert_hot_thread' "$TR")" 2
BC=0; rm -rf "$DEV_DIR/now"; dev_scan; dev_sample
is "no wrong date before boot is complete" "$(cut -d'|' -f1 "$EV" | sort -u) $([ -e "$DEV_DIR/now/samples" ] && echo sample)" "early boot "; BC=1
printf '%s\n' '0|n0|90|Discharging' '7200|n1|80|Discharging' '10000|c|85|Charging' '20000|a|80|Discharging' '27200|b|77|Discharging' '48800|z|75|Discharging' > "$T/bat"
is "quietest stretch skips the charger" "$(dev_idle "$T/bat")" "b|z|6.0|2|0.3"
is "no answer from too little data" "$(head -3 "$T/bat" > "$T/b2"; dev_idle "$T/b2")" ""
printf '%s\n' '0|a|64|Discharging' '7000|b|52|Discharging' '9000|c|57|Discharging' '52300|z|36|Discharging' > "$T/bat3"
is "charging nobody saw still splits a stretch" "$(dev_idle "$T/bat3")" "c|z|12.0|21|1.7"
dev_known 'WARNING: block/bdev.c:652 blkdev_flush_mapping+0x134/0x144|oplus_bsp_dfr_kmsg_wb'; is "known driver message" $? 0
dev_known 'WARNING: block/bdev.c:652 blkdev_flush_mapping+0x134/0x144|kernel'; is "same line without that driver is still raised" $? 1
dev_known 'x: INFO: task cpudmof/3:1118 blocked for more than 60 seconds.|kernel'; is "parked driver thread" $? 0
dev_known 'x: INFO: task kswapd0:94 blocked for more than 60 seconds.|kernel'; is "other stuck task is raised" $? 1
DMF="$T/dm"; echo '[  100.5] a' > "$DMF"; : > "$DEV_DIR/now/beat"; _prev=""; dev_beat 0; echo '[  290.1] a' > "$DMF"; dev_beat 180
is "on time" "$(cat "$DEV_DIR/now/beat")" "2|0"
echo '[ 1470.1] a' > "$DMF"; dev_beat 180; is "a pause is counted" "$(cat "$DEV_DIR/now/beat")" "3|1000"
is "and shown" "$(dev_status | grep -c 'paused for 16 min')" 1
printf '%s\n' '[ 9.1] wlan: bssid aa:bb:cc:dd:ee:ff ssid: HomeNet ip 192.168.1.20 fe80:1:2:3:4:5 imei 123456789012345 sn AB12CD34' '[ 9.15] WMA: src addr 74:125:68:188 Src_mac: 58:9c:fc:**:**:3b' '[ 9.2] pc : foo+0x1c/0x20' > "$DMF"
dev_enable() { mkdir -p "$DEV_DIR"; : > "$DEV_DIR/on"; }; dev_start() { :; }; dev_enable
cp "$T/bat" "$DEV_DIR/now/samples"; echo 'd|b|1|WARNING: test event|some_driver' > "$EV"; echo 'trace text here' > "$TR"
dev_export >/dev/null; X="$(ls "$T/dl"/X1-log-*.txt)"
is "export is complete" "$(tail -n 1 "$X")" "######## END"
sect() { sed -n "/^######## $1/,/^\$/p" "$X"; }
is "export has the events" "$(sect EVENTS | grep -c 'some_driver$')" 1
is "export has the traces" "$(sect TRACES | grep -c 'trace text here')" 1
is "export has the battery samples" "$(sect BATTERY | grep -c charging)" "$(grep -c charging "$DEV_DIR/now/samples")"
is "private details removed" "$(grep -cE 'aa:bb:cc|HomeNet|192\.168|74:125|58:9c|fe80:1|123456789012345|AB12CD34' "$X")" 0
is "firmware version kept" "$(grep -c '17.0.1.202' "$X")" 1
is "kernel addresses kept" "$(grep -c 'foo+0x1c/0x20' "$X")" 1
REL=6.6.118-other-4k; dev_scan
is "a new kernel starts fresh and keeps the last" "$(cat "$DEV_DIR/prev/kernel" | cut -d' ' -f1)" 6.6.118-android15-8-gc4127a25dcf3-ab15863337-4k
dev_disable; is "switch off" "$(dev_status | grep -c 'Recording *: off')" 1
exit "$fail"
