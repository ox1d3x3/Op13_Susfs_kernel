#!/usr/bin/env bash
# Build the flashable module zip: module/build.sh [output dir, default ./dist]
set -euo pipefail
mkdir -p "${1:-dist}"
out="$(cd "${1:-dist}" && pwd)"
cd "$(dirname "$0")"
ver="$(sed -n 's/^version=//p' module.prop)"
for f in *.sh ox/*.sh; do [ "$f" = build.sh ] || sh -n "$f"; done
zip="$out/X1KernelManager-v${ver//./_}_OP13.zip"
rm -f "$zip"
zip -qr9X "$zip" . -x build.sh -x 'tests/*'
sha256sum "$zip"
