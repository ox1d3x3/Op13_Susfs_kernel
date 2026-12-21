# OP13 GKI Kernel — BakaSU v113 · SukiSU Nova v116

Daily‑driver **Linux 6.6.118 GKI 2.0** kernel for the **OnePlus 13** (`sun` /
`SM8750`), built for **ColorOS 17 (Android 17)**. Default identity is now
**ColorOS 17 Global** (`CPH2653_17.0.0.102 EX01`); the CN value is one input away.

> ⚠️ Flashing kernels can bootloop or soft‑brick a device. Back up `boot` /
> `init_boot` first. See the README "Safety first" section before flashing.

## Pick your build

| Lane | Workflow | Driver | SUSFS | Manager APK |
|---|---|---|---|---|
| **BakaSU v112** (recommended) | `Build_ReSukiSU.yml` | BakaSU `main` @ `8f80c06` | `c7f303f` (v2.4.0) | a **current** BakaSU manager (UAPI 6) |
| **SukiSU Nova v115** | `Build SukiSU_Ultra.yml` | SukiSU‑Nova `builtin` @ `4bec532` | `c7f303f` (v2.4.0) | **SukiSU Nova v3.0.0+** (`com.sukisu.nova`) |

Shared pins: kernel `2a4726b` (6.6.118), assets `1f68e2c`, Baseband‑Guard
`a5b57f1`, AnyKernel3 `020dfec`, toolchain CCTV18 Clang 18 `r510928`.

## BakaSU v113 · SukiSU Nova v116 (2026-12-21)

Verified on device (ColorOS 17.0.1.202 Global): boots, root works, AERA opens,
`oplus_bsp_zram_opt` loads. BakaSU build 50, SukiSU Nova build 236.

### BakaSU v113: UAPI 7 driver (fixes "kernel update required")
- BakaSU manager **v1.0.0** raised the kernel interface from UAPI 6 to **UAPI 7**,
  so v112 kernels showed a red "kernel update required" warning.
- Driver `8f80c06` -> **`e5445ab`** (BakaSU main 2026-12-20, v1.0.0 line, UAPI 7):
  UID-policy snapshots, volume-up fastbootd rescue, seccomp / SELinux / build fixes.
- **Manager:** BakaSU **v1.0.0+**. Older managers no longer match.
- `KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS` is now **off**, following BakaSU upstream
  (`56053a4`): hiding KernelSU symbols breaks modules that look them up
  (YukiZygisk and similar). Other SUSFS hiding is unchanged.

### SukiSU Nova v116
- Driver unchanged (`builtin` `4bec532`): Nova's current release, v3.0.0, is still
  UAPI 6, and `builtin` is Nova's newest SUSFS-integrated kernel. Nova `main` is
  already UAPI 7 but has no SUSFS integration; update when Nova syncs `builtin`.
- SELinux-hide hooks stay on (full link verified with the new SUSFS).

### SUSFS `c7f303f` -> `a981a80` (both lanes, still v2.4.0)
- sus_path: fixed hidden paths leaking to isolated app processes.
- selinux_hide: stores and compares `type_value` (more precise matching).
- symbol_hide: fixed hiding of legitimate symbols; KernelSU sync.

### Unchanged and still enforced by the build
- Restored vendor hook `android_vh_mm_get_zone_mark` (AERA after the 17.0.1.202 OTA).
- ZRAM / ZSMALLOC as modules, Baseband Guard not blocking `recovery` / `boot`.

## What's new since BakaSU v111 / SukiSU v114

### SUSFS v2.4.0 (both lanes)
- **Priority‑UID filter** (new, enabled): hides chosen app UIDs from
  `getpriority` / `setpriority` / `ioprio_get` / `ioprio_set` — another way
  detectors probed for root apps.
- **sus_path UID filter** (new): per‑UID control of path hiding.
- **SELinux hiding rebuilt** on upstream KernelSU code, plus fixes
  (`inode_setxattr` hooks, full‑tuple comparison, rate‑limited logging).
- Upstream rebased SUSFS onto 6.6.143; verified to apply to our 6.6.118 source
  with only the known, handled `task_mmu.c` hunk.
- Both lanes use the same SUSFS again (v114 needed an older SUSFS pin for SukiSU).

### BakaSU v112
- Driver `4ca505a` (2026‑11‑28): synced with SUSFS v2.4.0, dedicated SUSFS
  SELinux‑hide path that also closes an avd‑seqno detection point SUSFS leaves
  (BakaSU `2b558ca`), SELinux generation‑tracking and policy fixes, module
  preinit + hot‑install support.
- **SELinux hiding now comes from SUSFS's hooks via BakaSU's SUSFS path** — the
  combination BakaSU supports upstream (it removed its "wait for SUSFS" block)
  and the one CCTV18's own 6.6.118 builder ships. The build log is checked to
  confirm BakaSU actually picked up the SUSFS hook.
- **Manager:** BakaSU moved to **UAPI 6**. Update to a current BakaSU manager
  build; older ones show root as unavailable.

### SukiSU Nova v115 (formerly SukiSU Ultra)
- **SukiSU Ultra was renamed SukiSU Nova upstream** (2026‑11‑16): new repo,
  new manager package `com.sukisu.nova`, versions restart at **v3.0.0**.
- Driver `builtin` @ `4bec532`: UAPI 6, SELinux‑hide fixes, mount_hide crash fix,
  priority‑UID filter support, KPM bridge rework.
- **Manager: SukiSU Nova v3.0.0+.** The old SukiSU Ultra v4.x managers
  (`com.sukisu.ultra`) do not work with this kernel. Install Nova, uninstall the
  old manager.
- Driver version is now taken from the driver's own Makefile (the v114 "force
  40900" trick for the old v4.2.0 manager is gone).
- Early manager scan at post‑fs‑data (fixes "Failed to grant Root!") is kept.

### ColorOS 17 Global identity
- Default `uname -r`: `6.6.118-android15-8-gc4127a25dcf3-ab15863337-4k`
  (stock ColorOS 17 Global, Google GKI build `ab15863337`).
- CN value (`…-g9bc34d5b0c79-abogki537459655-4k`) is documented in the input.

### Custom recovery fix: Baseband Guard no longer blocks `recovery`
- Baseband Guard's Kconfig turns on `BBG_BLOCK_RECOVERY` by default, which denies
  root writes to the `recovery` partition from Android. Every build since
  BakaSU v110 / SukiSU v113 had it, so a custom recovery such as **AERA** could
  not be installed or updated from Android on our kernel (it worked again only
  after flashing stock boot).
- Now explicitly `BBG_BLOCK_RECOVERY=n` and `BBG_BLOCK_BOOT=n`; modem/baseband
  protection is unchanged. The build fails if either block option is on
  (`_ox_debug/bbg-config.txt`).
- Note: AERA has no kernel of its own (`BOARD_EXCLUDE_KERNEL_FROM_RECOVERY_IMAGE`),
  so in recovery it runs on whatever kernel is in `boot` — i.e. ours.

### BakaSU 8f80c06 (2026-12-02)
- `ksu_advance_original_types` compat layer: keeps BakaSU's SELinux-hide
  side-channel fix effective when other kernel modules call into it.
- Preinit runner build fix for kernels that don't export `CLANG_FLAGS` (not
  triggered on 6.6, which exports it; taken for currency).

### Flash fix: 64-bit AnyKernel3 tools
- The flash zip used osm0sis/AnyKernel3's **32-bit ARM** `busybox` / `magiskboot`.
  The Snapdragon 8 Elite is **64-bit only**, so any flasher that runs the zip's
  own tools (e.g. the SukiSU Nova manager) aborted with
  `Busybox setup failed. Aborting...`.
- The AnyKernel3 scripts stay on the pinned osm0sis `020dfec`; only the tool
  binaries are now the ARM64 set CCTV18 ships for these phones
  (`cctv18/AnyKernel3` @ `091ee58`: Magisk busybox 1.36.1.1, magiskboot, …).
  The build fails if any tool is not AArch64; the list is in
  `_ox_debug/ak3-tools.txt`.

### Custom recovery (AERA) boots again: ZRAM back to stock modules
- **Root cause, found by on-device bisect:** every release built ZRAM and ZSMALLOC
  *into* the kernel (`=y`). Stock GKI ships them as modules (`=m`), and recovery's
  first-stage init loads the firmware's `zram.ko` / `zsmalloc.ko`. Against a kernel
  that already has them the load fails, and first-stage init treats a failed module
  load as fatal, so AERA hung at the boot logo (before adb). Normal Android loads
  them later and tolerates the failure, which is why only recovery broke.
- Now `ZRAM=m`, `ZSMALLOC=m` like stock; the firmware's ZRAM module is used.
  `CRYPTO_LZ4=y` stays built in, so **LZ4 is available** and is selected at runtime
  (ColorOS / X1 Kernel Manager). The build fails if ZRAM is ever built in again
  (`_ox_debug/zram-config.txt`).
- Diagnosis: SUSFS, the root driver, BakaSU preinit, Baseband Guard, ADIOS,
  Re:Kernel, network tweaks and BBR were each tested on device and are **not**
  involved.

### Custom recovery (AERA) after the ColorOS 17.0.1.202 OTA: missing vendor hook restored
- **Symptom:** after updating to ColorOS 17.0.1.202 (or the matching Android 17 OTA),
  AERA hung at the boot logo again on our kernel while Android booted normally.
- **Root cause, found from the on-device boot log:** the OTA ships a new OnePlus ZRAM
  module, `oplus_bsp_zram_opt`, that needs the vendor hook
  `android_vh_mm_get_zone_mark`. Google's stock GKI (`ab15863337`) has it; the OnePlus
  source drop we build from does not:
  `oplus_bsp_zram_opt: Unknown symbol __tracepoint_android_vh_mm_get_zone_mark`.
  Android skips a module that fails to load, but recovery's first-stage init stops on
  the first failure, so AERA hung.
- **Fix:** the hook is added exactly as in the Android common kernel (declaration in
  `include/trace/hooks/vmscan.h`, call in `pgdat_balanced()` in `mm/vmscan.c`, GPL
  export in `drivers/android/vendor_hooks.c`). The step is idempotent and the build
  fails if the symbol is missing from the finished kernel
  (`_ox_debug/vendor-hooks.txt`).
- **Bonus:** ColorOS's own ZRAM optimisation module now loads in normal Android too,
  as on stock (it was silently failing on our kernel).
- Verified on device (BakaSU build 49): `oplus_bsp_zram_opt` loaded, no unknown
  symbols, AERA opens.

### Correction: NTSYNC was never built
- Earlier notes listed NTSYNC as "On". It does not exist in this 6.6.118 source
  (it arrived in Linux 6.14), so the option was silently dropped in every build.
  It is no longer claimed.

### Build fix
- **SUSFS v2.4.0 does not compile with SUSFS logging off** (upstream bug from
  `5000d11`: the new rate‑limited log macros have no "logging off" version). We
  keep logging off to save battery, so the workflows add the two missing no‑op
  defines. Guarded: it does nothing once upstream fixes it. Result is in
  `_ox_debug/susfs-logmacro-repair.txt`.

### Housekeeping
- Removed the leftover `Build KSUN.yml` (archived copy stays in
  `docs/deprecated/`) and the empty `.github/assets/Test.txt`.
- AnyKernel3 deliberately kept at `020dfec`: newer commits only swap in a
  **beta** magiskboot, with no benefit for this device.

## After flashing — check
- `uname -r` ends in `-ab15863337-4k` (Global) with no `+`
- the manager shows root as available (UAPI match)
- `su` works from Termux/adb and App Profile saves
- your SUSFS userspace (module / `ksu_susfs`) is one built for **SUSFS v2.4.0**
- `lsmod | grep zram_opt` lists `oplus_bsp_zram_opt` (ColorOS 17.0.1.202+)
- in the build artifact: `_ox_debug/pairing.txt` = `pairing: OK`,
  `susfs-config-audit.txt` all `OK`, `cve-status.txt` / `sec-posix-timers.txt`
  = applied
