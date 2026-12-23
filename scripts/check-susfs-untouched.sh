#!/bin/sh
# Fail if any security backport edits a file that SUSFS also edits.
# usage: check-susfs-untouched.sh <susfs kernel_patches dir> <susfs .patch> <security patch>...
# Keeps "security fix" and "privacy feature" changes apart, so a backport can never
# silently alter how SUSFS hides paths, mounts, maps, file stats, uname or cmdline.
set -eu
dir="$1"; main="$2"; shift 2
[ -s "$main" ] || { echo "::error::SUSFS patch not found: $main"; exit 1; }
[ $# -gt 0 ] || { echo "::error::no security patches given"; exit 1; }
tmp="$(mktemp -d)"; trap 'rm -rf "${tmp:?}"' EXIT
touched() { sed -n 's#^+++ b/\([^[:space:]]*\).*#\1#p' "$@" | sort -u; }
{ touched "$main"; (cd "$dir" && find fs include -type f 2>/dev/null); } | sort -u > "$tmp/susfs"
touched "$@" > "$tmp/security"
[ -s "$tmp/susfs" ] && [ -s "$tmp/security" ] || { echo "::error::could not read the patch file lists"; exit 1; }
if comm -12 "$tmp/susfs" "$tmp/security" | grep . > "$tmp/both"; then
  echo "::error::security fixes and SUSFS both edit: $(tr '\n' ' ' < "$tmp/both"). Review by hand before shipping."
  exit 1
fi
echo "SUSFS untouched: $(wc -l < "$tmp/security") security-patched files, $(wc -l < "$tmp/susfs") SUSFS files, no overlap"
