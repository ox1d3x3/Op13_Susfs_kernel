#!/system/bin/sh
# X1 Kernel Manager installer
MOD_VER="$(sed -n 's/^version=//p' "$MODPATH/module.prop" 2>/dev/null)"

STATE_DIR="/data/adb/ox_kernel_manager"

if command -v ui_print >/dev/null 2>&1; then
  DEVICE="$(getprop ro.product.device 2>/dev/null)"
  [ -z "$DEVICE" ] && DEVICE="$(getprop ro.product.name 2>/dev/null)"
  ANDROID="$(getprop ro.build.version.release 2>/dev/null)"

  ui_print "===================================================="
  ui_print " X1 Kernel Manager (OP13)"
  ui_print " Version ${MOD_VER}"
  ui_print " GitHub: @ox1d3x3"
  ui_print "                   __   __  __"
  ui_print "                  \\ \\ / / /_ |"
  ui_print "                   \\ V /   | |"
  ui_print "                    > <    | |"
  ui_print "                   / . \\   | |"
  ui_print "                  /_/ \\_\\  |_|"
  ui_print "===================================================="
  ui_print " Device   : $DEVICE"
  ui_print " Android  : $ANDROID"
  ui_print " StateDir : $STATE_DIR"
  ui_print " ModuleID : ox_op13_kernel_manager"
  ui_print " Features : profiles, ZRAM, RAM expand, app optimiser,"
  ui_print "            SUSFS v2.4.0 privacy + integrity engine"
  ui_print " Target   : Oneplus ox1d3x3 Builds"
  ui_print "===================================================="
  ui_print ""
fi

# --- v2.10.0: install the bundled ksu_susfs tool with correct perms ----------
# The privacy engine drives this binary. It is bundled at ox/bin/ksu_susfs.
if [ -f "$MODPATH/ox/bin/ksu_susfs" ]; then
  set_perm "$MODPATH/ox/bin/ksu_susfs" 0 0 0755
  command -v ui_print >/dev/null 2>&1 && ui_print "- ksu_susfs privacy tool installed (SUSFS v2.4.0 userspace)."
else
  command -v ui_print >/dev/null 2>&1 && ui_print "! ksu_susfs tool missing from zip; privacy engine will be inert."
fi

# --- v2.10.0: seed privacy defaults on FIRST install only ---------------------
# Per the build brief, uname spoofing is ON by default. We seed the config.prop
# fallback store (the same file ox/common.sh cfg_get reads) and mark it done with
# a sentinel so upgrades never clobber the user's later choices. We deliberately
# write config.prop rather than ksud config here: ksud may not be callable from
# the installer context, and cfg_get falls back to this file anyway.
mkdir -p "$STATE_DIR" 2>/dev/null || true
CFG_FILE="$STATE_DIR/config.prop"
if [ ! -f "$STATE_DIR/.privacy_seeded_v2100" ]; then
  for kv in \
    "privacy_enable=1" \
    "privacy_susmap=1" \
    "privacy_avc_spoof=1" \
    "privacy_uname_spoof=1" \
    "privacy_cmdline_spoof=0" \
    "privacy_hide_mounts=1" \
    "integ_enable=1" \
    "integ_coop=1" \
    "integ_sync_trickystore=0"; do
    k="${kv%%=*}"; v="${kv#*=}"
    # only add if the key is not already present, so we never override the user
    if ! grep -q "^${k}=" "$CFG_FILE" 2>/dev/null; then
      echo "${k}=${v}" >> "$CFG_FILE" 2>/dev/null || true
    fi
  done
  : > "$STATE_DIR/.privacy_seeded_v2100" 2>/dev/null || true
  command -v ui_print >/dev/null 2>&1 && ui_print "- Privacy defaults seeded (TrickyStore sync off until you enable it)."
fi

# --- v2.14.0: seed the new privacy keys once (never overrides your choices) ----
if [ ! -f "$STATE_DIR/.seeded_v2140" ]; then
  grep -q "^privacy_prio_filter=" "$CFG_FILE" 2>/dev/null || echo "privacy_prio_filter=1" >> "$CFG_FILE" 2>/dev/null
  grep -q "^dexopt_auto=" "$CFG_FILE" 2>/dev/null || echo "dexopt_auto=0" >> "$CFG_FILE" 2>/dev/null
  : > "$STATE_DIR/.seeded_v2140" 2>/dev/null || true
fi
# v2.17.0: the battery report moved to OP Debloat. Stop the v2.16 charging
# logger if it is running and remove its data, so nothing runs twice.
for _p in $(pgrep -f "oxkm.sh battlog-run" 2>/dev/null); do kill "$_p" 2>/dev/null; done
rm -f "$STATE_DIR/battlog.pid" "$STATE_DIR/charge_session.cur" "$STATE_DIR/charge_sessions.csv" "$STATE_DIR/battery_daily.csv" 2>/dev/null
KSU_MODULE=ox_op13_kernel_manager ksud module config delete batt_log >/dev/null 2>&1 || true

# drop caches from older versions so this boot re-detects the root driver
rm -f "$STATE_DIR/rootimpl.cache" 2>/dev/null

if command -v ui_print >/dev/null 2>&1; then
  ui_print "- Installing into: $MODPATH"
  ui_print "- Open the manager after reboot; SUSFS privacy applies at boot."
  ui_print "- After an OTA or ROM install: System tab > Optimise apps."
fi
