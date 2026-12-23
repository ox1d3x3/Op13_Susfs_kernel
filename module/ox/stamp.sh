#!/system/bin/sh
# Kernel Engine: hand the running kernel's build stamp to the WebUI, which verifies it.
# Read-only. Always reads the live kernel, never the cached config.
stamp_read() {
  _s="${STAMP_SRC:-/proc/config.gz}"; _l=""; _z=""
  for _z in "zcat" "toybox zcat" "gunzip -c" "gzip -dc" "busybox zcat" "/data/adb/ksu/bin/busybox zcat"; do
    _l="$($_z "$_s" 2>/dev/null | tail -n 1)"
    [ -n "$_l" ] && break
  done
  [ -n "$_l" ] || { echo "read=0"; return 0; }
  _b="${_l#\# }"
  case "$_b" in "$_l"|*[!A-Za-z0-9+/=]*) _b="" ;; esac
  [ "${#_b}" -ge 200 ] || _b=""
  echo "read=1"
  echo "blob=$_b"
  [ -z "$_b" ] || echo "sha=$($_z "$_s" 2>/dev/null | sed '$d' | sha256sum | cut -d' ' -f1)"
}
