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
exit "$fail"
