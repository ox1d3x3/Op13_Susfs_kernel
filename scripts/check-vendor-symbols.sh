#!/usr/bin/env bash
# Fails if the built kernel does not export a symbol that vendor modules may use.
# usage: check-vendor-symbols.sh <System.map> <abi symbol list>...
#
# Android skips a module that fails to load. Custom recovery (AERA) stops at the
# first failure and hangs at the logo, so one missing export matters.
set -euo pipefail
map="$1"; shift
exported="$(mktemp)"; trap 'rm -f "$exported"' EXIT
sed -n 's/^.* __ksymtab_\([A-Za-z0-9_]*\)$/\1/p' "$map" | sort -u > "$exported"
[ "$(wc -l < "$exported")" -gt 1000 ] || { echo "::error::$map has no usable export table"; exit 1; }
# Exported by rfkill.ko and libarc4.ko, which GKI ships as modules (modules.bzl).
in_gki_modules='^(rfkill_[a-z_]+|arc4_(crypt|setkey))$'
rc=0
for list in "$@"; do
  wanted="$(sed 's/[[:space:]]//g' "$list" | grep -vE '^(\[|#|$)' | grep -vE "$in_gki_modules" | sort -u)"
  missing="$(comm -23 <(printf '%s\n' "$wanted") "$exported")"
  total="$(printf '%s\n' "$wanted" | wc -l)"
  if [ -n "$missing" ]; then
    n="$(printf '%s\n' "$missing" | wc -l)"
    echo "::error title=vendor-symbols::$(basename "$list"): $n of $total not exported: $(printf '%s\n' "$missing" | head -40 | tr '\n' ' ')"
    rc=1
  else
    echo "::notice title=vendor-symbols::$(basename "$list"): all $total symbols exported"
  fi
done
exit "$rc"
