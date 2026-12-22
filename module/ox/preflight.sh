#!/system/bin/sh
# X1 Kernel Manager - attestation preflight / over-hiding detector
# v2.12.0
#
# Purpose: a device that ATTESTS StrongBox in a viewer can still fail Google
# Wallet / Play Integrity because a HIDING layer is over-hiding -- most commonly
# Google's own packages being hidden from each other, which breaks DroidGuard
# (com.google.android.gms.unstable). This module cannot beat Wallet, but it CAN
# find the self-inflicted misconfigurations that look like a privacy win and are
# actually why the verdict never completes.
#
# Everything here is READ-ONLY. It never edits another module's config; it
# reports and tells you what to change, because those modules own their files.
#
# Sourced by ox/common.sh after integrity.sh.

# Packages that must NEVER be hidden from each other / from GMS, or DroidGuard
# and Play Integrity break. Sources: PlayIntegrityFork troubleshooting
# ("GMS must NOT be on the DenyList"), repeated HMA/Play Store lockups when
# Play Store/Services are hidden.
# Hiding THESE from other apps breaks DroidGuard / Play Integrity. Wallet and
# GPay are deliberately NOT here: putting them in a hiding scope (so root apps
# are hidden FROM them) is the normal, correct use and must not be flagged.
PREFLIGHT_NEVER_HIDE="com.google.android.gms com.android.vending com.google.android.gsf com.google.android.gms.unstable com.google.android.gsf.login"

# The apps whose verdict people actually care about (targets, not to be hidden-from-GMS).
PREFLIGHT_TARGET_HINT="com.google.android.apps.walletnfcrel com.google.android.apps.nbu.paisa.user"

# ---- HMA (Hide My Applist / HMA-OSS) inspection ------------------------------
# HMA service data lives at /data/misc/hide_my_applist_<random>/config.json.
# Schema (verified against HMAService.kt / JsonConfig.kt):
#   { "scope": { "<pkg>": {useWhitelist, excludeSystemApps, applyTemplates[], extraAppList[]} },
#     "templates": { "<name>": {isWhitelist, appList[]} } }
# A package present as a KEY in "scope" has hiding ENABLED for it.
hma_config_file() {
  for d in /data/misc/hide_my_applist_*; do
    [ -f "$d/config.json" ] && { echo "$d/config.json"; return 0; }
  done
  echo ""
}

# crude but dependency-free: list the packages that have hiding enabled (scope keys)
hma_scoped_pkgs() {
  f="$(hma_config_file)"; [ -z "$f" ] && return 0
  # No jq on Android. Prefer python3 for correct JSON parsing; fall back to a
  # brace-scoped grep of the "scope" object's top-level package keys.
  python3 - "$f" 2>/dev/null <<'PY' || _hma_scoped_fallback "$f"
import json,sys
try:
    d=json.load(open(sys.argv[1]))
    for k in (d.get("scope") or {}).keys():
        print(k)
except Exception:
    sys.exit(1)
PY
}

# Fallback when python3 is unavailable on the device: grep keys under "scope".
_hma_scoped_fallback() {
  # Print quoted tokens that look like package names appearing after "scope".
  sed -n '/"scope"[[:space:]]*:/,/}[[:space:]]*}/p' "$1" 2>/dev/null \
    | grep -oE '"[a-zA-Z][a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+"[[:space:]]*:[[:space:]]*\{' \
    | grep -oE '"[^"]+"' | tr -d '"' | sort -u
}

# ---- root manager DenyList / umount profile inspection ----------------------
# If Google packages are on the DenyList (KSU app profile umount) that also
# breaks PIF. We can read the same allowlist file the Hiding tab already parses.
denylisted_google() {
  al="/data/adb/ksu/.allowlist"
  [ -f "$al" ] || return 0
  names="$(tr -c '[:print:]' '\n' < "$al" 2>/dev/null | grep -E '^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z0-9_]+)+$' | sort -u)"
  for g in $PREFLIGHT_NEVER_HIDE; do
    printf '%s\n' "$names" | grep -qx "$g" && echo "$g"
  done
}

# ---- the preflight report ---------------------------------------------------
preflight_check() {
  problems=0
  ui_sec "HideMyApplist" "Google packages must never be hidden"
  f="$(hma_config_file)"
  if [ -n "$f" ]; then
    ui_row "Config" "$f"
    scoped="$(hma_scoped_pkgs)"
    bad=""
    for g in $PREFLIGHT_NEVER_HIDE; do
      printf '%s\n' "$scoped" | grep -qx "$g" && bad="$bad $g"
    done
    if [ -n "$bad" ]; then
      ui_chips "Hidden Google core" "$bad" bad
      ui_note "This breaks DroidGuard / Play Integrity. In HMA > App manage, turn hiding off for these. HMA should hide root apps FROM your targets, never Google's own packages." bad
      problems=$((problems+1))
    else
      n=$(printf '%s\n' "$scoped" | grep -c . 2>/dev/null)
      ui_row "Hiding enabled for" "$n app(s), no Google core package" ok
      for wpkg in com.google.android.apps.walletnfcrel com.google.android.apps.nbu.paisa.user; do
        printf '%s\n' "$scoped" | grep -qx "$wpkg" && \
          ui_note "$wpkg is itself in the hide scope. Usually fine; if Wallet provisioning fails, test with hiding off for it." info
      done
    fi
  else
    ui_row "HMA" "not detected"
  fi

  ui_sec "DenyList / umount"
  dg="$(denylisted_google)"
  if [ -n "$dg" ]; then
    ui_chips "Google core denied" "$dg" bad
    ui_note "Play Integrity Fix needs com.google.android.gms NOT denied. Remove these and reboot." bad
    problems=$((problems+1))
  else
    ui_row "Google core" "not on the DenyList" ok
  fi

  ui_sec "SUSFS hide list"
  if command -v priv_default_paths >/dev/null 2>&1 && priv_default_paths 2>/dev/null | grep -qiE "/data/data/com.google|/data/user/0/com.google|vending|gms"; then
    ui_row "Google data paths" "present in hide list" bad; problems=$((problems+1))
  else
    ui_row "Google data paths" "none hidden" ok
  fi

  ui_sec "Keystore engines"
  if command -v integ_is_alwaysstrong >/dev/null 2>&1 && integ_is_alwaysstrong && integ_has_teesim_standalone; then
    ui_row "Engines" "AlwaysStrong + standalone TEESimulator (conflict)" bad; problems=$((problems+1))
  else
    ui_row "Engines" "no dual-engine conflict" ok
  fi

  ui_sec "Result"
  if [ "$problems" = 0 ]; then
    ui_tile "Issues" "0" "no over-hiding found" ok
    ui_note "If Wallet still fails, the likely cause is a revoked keybox. Nothing on the device can defeat Wallet's own server-side checks; this only removes self-inflicted signals." info
  else
    ui_tile "Issues" "$problems" "fix the red items" bad
    ui_note "Fix the red items, clear Play Store + Play services + Wallet storage, reboot, wait about 10 minutes, then test again." warn
  fi
}
