#!/system/bin/sh
# X1 Kernel Manager - integrity-stack integration engine
# v2.11.1
#
# This file is sourced by ox/common.sh (after privacy.sh). It makes the SUSFS
# privacy layer COOPERATE with a user's existing attestation stack instead of
# duplicating or fighting it.
#
# Division of labour:
#   Attestation (Play Integrity DEVICE/STRONG, verified-boot, build fingerprint)
#     -> owned by the user's TrickyStore + keybox + PlayIntegrityFix/Fork.
#   Filesystem / process / mount / uname hiding
#     -> owned by this module via SUSFS (ox/privacy.sh).
#   Per-app targeting (Wallet, GPay, banking)
#     -> coordinated here: the SAME app list is fed to BOTH the root manager's
#        umount list (which is what makes SUSFS hiding apply to that app) AND,
#        with consent, TrickyStore's target.txt (so its keybox covers that app).
#
# Everything is detection-gated: absent tools are reported, never assumed.

# ---- known integration points (verified against upstream sources) -----------
TS_DIR="/data/adb/tricky_store"                       # TrickyStore config dir
TS_TARGET="$TS_DIR/target.txt"
TS_KEYBOX="$TS_DIR/keybox.xml"
TS_SPOOF="$TS_DIR/spoof_build_vars"
TS_MOD="/data/adb/modules/tricky_store"
# The module id "tricky_store" is reused by several very different engines:
#   - classic TrickyStore (5ec1cff) -- edits target.txt itself, static.
#   - AlwaysStrong / TEESimulator-RS -- REGENERATES target.txt and teesim
#     config on every Action and hourly. It OWNS the file; we must not write it.
# Detect the AlwaysStrong/TEESimulator family so we never fight it.
AS_MARKERS="/data/adb/tricky_store/build_target_txt.sh /data/adb/teesim /data/adb/modules/tricky_store/attest /data/adb/modules/tricky_store/tee_classes.dex"
PIF_MOD="/data/adb/modules/playintegrityfix"          # PlayIntegrityFix / Fork
PIF_JSON_CANDIDATES="$PIF_MOD/pif.json $PIF_MOD/custom.pif.json /data/adb/pif.json"
SHAMIKO_MOD="/data/adb/modules/zygisk_shamiko"

# The persistent per-app target list this module manages.
TARGET_APPS_FILE="${STATE_DIR:-/data/adb/ox_kernel_manager}/target_apps.txt"

# Curated defaults: the apps most people want hidden. GMS is where DroidGuard /
# Play Integrity runs; the Wallet/GPay packages cover tap-to-pay.
integ_default_targets() {
  cat <<'EOF'
com.google.android.gms
com.android.vending
com.google.android.apps.walletnfcrel
com.google.android.apps.nbu.paisa.user
com.nianticlabs.pokemongo
EOF
}

# ---- module presence + enabled state ----------------------------------------
_mod_present() { [ -d "$1" ]; }
_mod_enabled() { [ -d "$1" ] && [ ! -f "$1/disable" ]; }

integ_has_trickystore() { _mod_enabled "$TS_MOD"; }
integ_is_alwaysstrong() {
  for m in $AS_MARKERS; do [ -e "$m" ] && return 0; done
  # description.txt / module.prop name mentions AlwaysStrong or TEESimulator
  grep -qiE "alwaysstrong|teesimulator|tee-simulator" "$TS_MOD/module.prop" 2>/dev/null && return 0
  return 1
}
integ_has_teesim_standalone() { _mod_enabled "/data/adb/modules/teesim"; }
integ_has_pif()         { _mod_enabled "$PIF_MOD"; }
integ_has_shamiko()     { _mod_enabled "$SHAMIKO_MOD"; }

# A non-empty keybox that is not the well-known "AOSP software" test keybox is a
# good sign; we can only check presence + size + a rough software-cert marker.
integ_keybox_state() {
  if [ ! -f "$TS_KEYBOX" ]; then echo "absent"; return; fi
  sz="$(wc -c < "$TS_KEYBOX" 2>/dev/null | tr -d ' ')"
  [ "${sz:-0}" -lt 200 ] 2>/dev/null && { echo "present-but-empty"; return; }
  if grep -qi "AOSP\|software" "$TS_KEYBOX" 2>/dev/null; then
    echo "present (looks like software/AOSP keybox)"
  else
    echo "present (custom keybox, $sz bytes)"
  fi
}

# ---- verified-boot / bootloader spoof detection -----------------------------
# The user says bootloader is already spoofed. Detect the live prop state so we
# know NOT to also spoof it from SUSFS (avoids a double-spoof conflict).
integ_vbstate() {
  vbmeta="$(getprop ro.boot.vbmeta.device_state 2>/dev/null)"
  vbstate="$(getprop ro.boot.verifiedbootstate 2>/dev/null)"
  flash="$(getprop ro.boot.flash.locked 2>/dev/null)"
  echo "device_state=${vbmeta:-?} verifiedbootstate=${vbstate:-?} flash.locked=${flash:-?}"
}

# Is the boot state already presenting as locked/green (i.e. spoof in place)?
integ_bootstate_spoofed() {
  vbmeta="$(getprop ro.boot.vbmeta.device_state 2>/dev/null)"
  vbstate="$(getprop ro.boot.verifiedbootstate 2>/dev/null)"
  case "$vbmeta:$vbstate" in
    locked:green) return 0 ;;
    *) return 1 ;;
  esac
}

# ---- target-app management --------------------------------------------------
integ_targets() {
  if [ -f "$TARGET_APPS_FILE" ]; then
    grep -vE '^\s*(#|$)' "$TARGET_APPS_FILE"
  else
    integ_default_targets
  fi
}

integ_add_target() {
  p="${1:-}"; [ -z "$p" ] && { echo "usage: integ add-target <package>"; return 2; }
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  [ -f "$TARGET_APPS_FILE" ] || integ_default_targets > "$TARGET_APPS_FILE"
  grep -qxF "$p" "$TARGET_APPS_FILE" 2>/dev/null || echo "$p" >> "$TARGET_APPS_FILE"
  echo "target added: $p"
}

integ_remove_target() {
  p="${1:-}"; [ -z "$p" ] && { echo "usage: integ remove-target <package>"; return 2; }
  mkdir -p "$STATE_DIR" 2>/dev/null || true
  [ -f "$TARGET_APPS_FILE" ] || integ_default_targets > "$TARGET_APPS_FILE"
  # v2.18.2: grep exits 1 when no line is left, so the last target could not be removed
  grep -vxF "$p" "$TARGET_APPS_FILE" > "$TARGET_APPS_FILE.tmp" 2>/dev/null
  [ -f "$TARGET_APPS_FILE.tmp" ] && mv -f "$TARGET_APPS_FILE.tmp" "$TARGET_APPS_FILE"
  echo "target removed: $p"
}

# resolve a package name to its uid (best-effort; needs pm)
_pkg_uid() {
  pm list packages -U "$1" 2>/dev/null | sed -n 's/.*uid:\([0-9]\+\).*/\1/p' | head -1
}

# ---- the coordination pipeline ----------------------------------------------
# For each target app: (1) add to the root manager's umount list so SUSFS hiding
# takes effect for it, (2) optionally sync into TrickyStore target.txt. SUSFS
# path/mount/map hiding (ox/privacy.sh) then applies to these now-umounted apps.

# (1) On these roots the kernel's default non-root profile already has
# umount_modules = true, so EVERY non-root app (Wallet, banking, GMS) is already
# marked umounted and SUSFS sus_* hiding already applies to it -- there is no
# per-package ksud umount CLI to call, and none is needed. What we CAN do is
# verify that the default-umount behaviour is actually on, and tell the user how
# to override per-app in their manager if they've changed it.
integ_umount_status() {
  kb="$(ksud_bin)"
  echo "  per-app module umount:"
  echo "    On $(root_impl 2>/dev/null) the kernel's default non-root profile has"
  echo "    umount_modules = true, so app processes (uid >= 10000) are marked"
  echo "    umounted by default. SUSFS path/mount/map hiding therefore already"
  echo "    applies to your target apps without any per-package registration."
  echo "    If you DISABLED umount for a specific app in your root manager's App"
  echo "    Profile, re-enable 'Umount modules' there for that app."
  # global module-mount registration (the mount-table hider) still helps:
  if [ -n "$kb" ]; then
    echo "    (global module-mount hiding is handled by the Hiding tab's mount"
    echo "     switch / boot-completed mount_hide_apply.)"
  fi
}

# (2) Sync targets into TrickyStore's target.txt.
# v2.11.1 rewrite. v2.11.0 had two real problems, both fixed here:
#  - it appended its block again on EVERY boot (the cleanup stripped its own
#    marker before searching for it), so target.txt grew by 5 lines per boot;
#  - it wrote "com.google.android.gms!" even if you had configured GMS in plain
#    leaf-hack mode. TrickyStore checks generate mode FIRST
#    (KeystoreInterceptor.kt), so that silently changed your attestation setup.
# Now: OFF unless you enable it, idempotent (managed block between BEGIN/END is
# replaced, never appended), a package you already list in ANY mode is never
# re-added or re-moded, and a backup is kept before the first write.
TS_BEGIN="# >>> X1 Kernel Manager managed targets (edit your own lines above) >>>"
TS_END="# <<< X1 Kernel Manager managed targets <<<"

_ts_user_lines() {
  # everything outside our managed block
  [ -f "$TS_TARGET" ] || return 0
  awk -v b="$TS_BEGIN" -v e="$TS_END" '$0==b{skip=1;next} $0==e{skip=0;next} !skip' "$TS_TARGET"
}

_ts_user_has_pkg() {
  # true if the user's own lines mention pkg in either mode (pkg or pkg!)
  _ts_user_lines | sed 's/[[:space:]]//g' | grep -qxE "$(printf '%s' "$1" | sed 's/[.]/\\./g')!?"
}

integ_sync_trickystore() {
  integ_has_trickystore || { echo "  TrickyStore: not installed; nothing to sync"; return 0; }
  if integ_is_alwaysstrong; then
    echo "  target.txt is owned by AlwaysStrong / TEESimulator-RS, which"
    echo "  regenerates it on every Action and hourly. This module will NOT"
    echo "  write it -- edit targets with AlwaysStrong's Action instead."
    return 0
  fi
  case "$(cfg_get integ_sync_trickystore 0)" in
    1|true|on|yes) ;;
    *) echo "  TrickyStore sync: off (your target.txt is left untouched)"; return 0 ;;
  esac
  mkdir -p "$TS_DIR" 2>/dev/null || true
  [ -f "$TS_TARGET" ] && [ ! -f "$TS_TARGET.x1bak" ] && cp -f "$TS_TARGET" "$TS_TARGET.x1bak" 2>/dev/null
  added=0
  managed=""
  for pkg in $(integ_targets); do
    _ts_user_has_pkg "$pkg" && continue
    case "$pkg" in
      com.google.android.gms) line="com.google.android.gms!" ;;   # TrickyStore README: generate mode for GMS
      *) line="$pkg" ;;
    esac
    managed="$managed$line
"
    added=$((added+1))
  done
  tmp="$TS_DIR/.x1_target.tmp"
  {
    _ts_user_lines
    if [ "$added" -gt 0 ]; then
      echo "$TS_BEGIN"
      printf '%s' "$managed"
      echo "$TS_END"
    fi
  } > "$tmp" && mv -f "$tmp" "$TS_TARGET"
  log "INTEG: TrickyStore sync added=$added (user lines preserved)"
  echo "  TrickyStore target.txt: $added package(s) managed; your own lines untouched."
}

# v2.11.1 one-time repair for phones that already ran v2.11.0:
#  - removes the duplicated managed lines v2.11.0 appended on each boot
#    (only exact duplicates and v2.11.0's old marker; first occurrence kept),
#  - backs up target.txt first,
#  - turns TrickyStore sync and the cmdline spoof off (they were defaults you
#    never explicitly chose, and one of them could change GMS attestation mode),
#  - reports if GMS now appears in BOTH modes so you can pick one yourself.
integ_migrate_v2111() {
  mk="$STATE_DIR/.migrated_v2111"
  [ -f "$mk" ] && return 0
  if [ -f "$TS_TARGET" ] && grep -q "managed by X1 Kernel Manager below this line" "$TS_TARGET" 2>/dev/null; then
    cp -f "$TS_TARGET" "$TS_TARGET.x1bak-v2110" 2>/dev/null
    awk '$0 ~ /managed by X1 Kernel Manager below this line/ {next}
         /^[[:space:]]*(#|$)/ {print; next}
         !seen[$0]++' "$TS_TARGET" > "$TS_TARGET.x1tmp" && mv -f "$TS_TARGET.x1tmp" "$TS_TARGET"
    log "INTEG: v2.11.1 repaired duplicated target.txt (backup: target.txt.x1bak-v2110)"
  fi
  cfg_set integ_sync_trickystore 0
  cfg_set privacy_cmdline_spoof 0
  integ_is_alwaysstrong && cfg_set integ_sync_trickystore 0
  : > "$mk" 2>/dev/null || true
}

# GMS listed as both "com.google.android.gms" and "com.google.android.gms!"?
integ_gms_mode_conflict() {
  [ -f "$TS_TARGET" ] || return 1
  grep -qx "com.google.android.gms" "$TS_TARGET" 2>/dev/null && grep -qx "com.google.android.gms!" "$TS_TARGET" 2>/dev/null
}

# Full coordination pass. Safe to call at boot and from the UI.
integ_apply_all() {
  echo "== X1 integrity coordination =="
  # 1. per-app umount is default-on in the kernel; report and guide.
  integ_umount_status
  # 2. sync target list into TrickyStore (attestation side)
  integ_sync_trickystore
  # 3. the SUSFS filesystem hiding is applied by privacy_apply_all (boot-completed)
  echo "== done =="
}

# ---- unified status ---------------------------------------------------------
# One dashboard covering the WHOLE stack so the user sees at a glance what is
# handling what. Green wording where a layer is active, plain where absent.
integ_dashboard() {
  ui_sec "Attestation layer" "your tools: keystore engine, keybox, PIF"
  if integ_has_trickystore; then
    if integ_is_alwaysstrong; then ui_row "Keystore engine" "AlwaysStrong / TEESimulator-RS" ok
      ui_note "AlwaysStrong owns target.txt; manage its targets from its own Action." info
    else ui_row "Keystore engine" "TrickyStore" ok; fi
    ks="$(integ_keybox_state)"; ui_row "Keybox" "$ks" "$(case "$ks" in present*) echo ok;; *) echo bad;; esac)"
    if [ -f "$TS_TARGET" ]; then ui_row "target.txt" "$(grep -cvE '^\s*(#|$)' "$TS_TARGET" 2>/dev/null) package(s)"
    else ui_row "target.txt" "none yet (use Sync targets)" warn; fi
    [ -f "$TS_SPOOF" ] && ui_row "Build spoof" "spoof_build_vars present" ok
  else
    ui_row "TrickyStore" "not installed" warn
  fi
  if integ_has_pif; then
    _fp=""; for j in $PIF_JSON_CANDIDATES; do [ -f "$j" ] && { _fp="$(basename "$j")"; break; }; done
    ui_row "Play Integrity Fix" "active${_fp:+ · $_fp}" ok
  else ui_row "Play Integrity Fix" "not installed"; fi
  integ_has_shamiko && ui_row "Shamiko" "active" ok
  ui_row "Verified boot" "$(integ_vbstate)" "$(integ_bootstate_spoofed && echo ok || echo warn)"
  if integ_bootstate_spoofed; then ui_note "Boot state already presents as locked/green." ok
  else ui_note "Boot state presents as unlocked; attestation relies on the keybox." warn; fi

  ui_sec "Filesystem layer" "this module (SUSFS)"
  sb="$(susfs_tool 2>/dev/null)"
  if [ -n "$sb" ]; then ui_row "SUSFS" "$("$sb" show version 2>/dev/null | head -1)" ok; else ui_row "ksu_susfs" "not found" bad; fi
  ui_row "Privacy engine" "$(priv_on privacy_enable 1 && echo on || echo off)" "$(priv_on privacy_enable 1 && echo ok || echo warn)"
  if [ -n "$(cfg_get privacy_uname_release "")$(cfg_get privacy_uname_version "")" ]; then u="custom strings"; else u="real strings"; fi
  ui_row "uname" "$(priv_on privacy_uname_spoof 1 && echo "spoof on, $u" || echo off)"
  ui_row "cmdline spoof" "$(priv_on privacy_cmdline_spoof 0 && echo on || echo off)"

  ui_sec "Target apps" "hidden from across both layers"
  ui_chips "Apps" "$(integ_targets | tr '\n' ' ')"

  ui_sec "Conflict checks"
  integ_conflict_report

  ui_sec "Exposures SUSFS cannot fix"
  integ_exposure_report
}

# v2.11.1: exposures SUSFS cannot fix, surfaced so you can act on them.
# Known root-related package names. GMS holds QUERY_ALL_PACKAGES, so any of
# these that are installed are visible to it through PackageManager -- SUSFS
# hides files, mounts and maps, not installed apps.
INTEG_ROOT_PKGS="com.resukisu.resukisu com.sukisu.nova com.sukisu.ultra me.weishu.kernelsu com.rifsxd.ksunext com.topjohnwu.magisk io.github.huskydg.magisk org.lsposed.manager com.tsng.hidemyapplist org.frknkrc44.hma_oss me.bmax.apatch io.github.vvb2060.magisk"

integ_exposure_report() {
  found=0
  installed="$(priv_installed_pkgs 2>/dev/null)"
  vis=""
  for p in $INTEG_ROOT_PKGS; do
    printf '%s\n' "$installed" | grep -qx "$p" && vis="$vis $p"
  done
  if [ -n "$vis" ]; then
    ui_chips "Visible root apps" "$vis" warn
    ui_note "SUSFS hides files, mounts and maps, not installed apps. Apps with package visibility can see these; use the manager's hide/rename option if it has one." warn
    found=1
  fi
  al="/data/adb/ksu/.allowlist"
  if [ -f "$al" ]; then
    names="$(tr -c '[:print:]' '\n' < "$al" 2>/dev/null | grep -E '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$' | sort -u)"
    for pkg in $(integ_targets); do
      if printf '%s\n' "$names" | grep -qx "$pkg"; then
        ui_note "$pkg has an App Profile entry: make sure it is not granted root and 'Umount modules' is on." warn
        found=1
      fi
    done
  fi
  if integ_gms_mode_conflict; then
    ui_note "target.txt lists GMS in both modes (gms and gms!). Keep the one your setup passes with." warn
    found=1
  fi
  [ "$found" = "0" ] && ui_note "None found." ok
  return 0
}

# Warn about the specific conflicts that matter when the user ALREADY runs an
# attestation stack. The big one: double-spoofing verified-boot from both
# TrickyStore/PIF AND this module's cmdline spoof can flip results.
integ_conflict_report() {
  warned=0
  if integ_is_alwaysstrong && integ_has_teesim_standalone; then
    ui_note "AlwaysStrong and standalone TEESimulator (teesim) are both enabled. They both hook keystore2/KeyMint and fight; disable the standalone teesim module and reboot." bad
    warned=1
  fi
  if integ_has_trickystore && priv_on privacy_cmdline_spoof 0; then
    ui_note "cmdline/bootconfig spoof is on while TrickyStore is active. That is redundant and can conflict: turn 'Spoof boot state' off in the Hiding tab." warn
    warned=1
  fi
  if integ_has_pif && priv_on privacy_uname_spoof 1; then
    ui_note "uname spoof and Play Integrity Fix target different surfaces and normally coexist." info
    warned=1
  fi
  c="$(susfs_configurators 2>/dev/null)"
  n=0; for _x in $c; do n=$((n+1)); done
  if [ "$n" -gt 1 ]; then
    ui_note "Multiple SUSFS configurators active ($c). Keep one so they do not fight each boot." warn
    warned=1
  fi
  [ "$warned" = "0" ] && ui_note "None: the layers are cleanly separated." ok
  return 0
}

# One-tap: coordinate the whole stack the RIGHT way for a user who already has an
# attestation setup. Backs off the redundant boot-state spoof, applies SUSFS
# filesystem hiding, targets the app list across both layers.
integ_harden_all() {
  echo "== X1 one-tap harden (cooperative) =="
  # If an attestation stack owns boot state, stop this module from also spoofing
  # it -- that is the "utilise those tools" behaviour, not fight them.
  if integ_has_trickystore || integ_bootstate_spoofed; then
    cfg_set privacy_cmdline_spoof 0
    echo "  boot-state spoof handed to your attestation stack (SUSFS cmdline spoof off)."
  fi
  # Apply SUSFS filesystem/uname hiding.
  if command -v privacy_apply_all >/dev/null 2>&1; then
    privacy_apply_all | sed 's/^/  /'
  fi
  # Coordinate per-app targeting across both layers.
  integ_apply_all | sed 's/^/  /'
  echo "== harden complete =="
  echo "Reboot once so app processes pick up the umount marks and SUSFS hiding."
}
