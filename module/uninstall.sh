#!/system/bin/sh
# Ox Kernel Manager - uninstall cleanup (best effort)
# Note: KernelSU removes module configs automatically on uninstall.
STATE_DIR="/data/adb/ox_kernel_manager"
rm -rf "$STATE_DIR" 2>/dev/null || true
