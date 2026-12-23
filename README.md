<!--
  Op13_Susfs_kernel — README
  Repo: ox1d3x3/Op13_Susfs_kernel
  README revision: 2026-12-23 (ColorOS 17 Global / Android 17 · BakaSU v118 · SukiSU Nova v121 · SUSFS v2.4.0)
-->

<h1 align="center">If This Kernel is useful to you, a ⭐ helps others find it.</h1>

<div align="center">

<img src="./.github/assets/hero.svg" alt="OP13 GKI Kernel banner — OnePlus 13, Android 17, BakaSU and SukiSU Nova with SUSFS" width="100%" />

<br/>

<!-- Build lanes -->
<a href="../../actions/workflows/Build_ReSukiSU.yml">
  <img alt="BakaSU build" src="https://img.shields.io/badge/build-BakaSU%20v118-0A84FF?style=flat-square&logo=github" />
</a>
<a href="../../actions/workflows/Build%20SukiSU_Ultra.yml">
  <img alt="SukiSU Nova build" src="https://img.shields.io/badge/build-SukiSU%20Nova%20v121-0A84FF?style=flat-square&logo=github" />
</a>

<br/>

<a href="../../releases">
  <img alt="Release" src="https://img.shields.io/github/v/release/ox1d3x3/Op13_Susfs_kernel?display_name=tag&sort=date&style=flat-square&label=Release&logo=github" />
</a>
<a href="../../releases">
  <img alt="Downloads" src="https://img.shields.io/github/downloads/ox1d3x3/Op13_Susfs_kernel/total?style=flat-square&label=Downloads&logo=github" />
</a>
<a href="../../commits">
  <img alt="Last Commit" src="https://img.shields.io/github/last-commit/ox1d3x3/Op13_Susfs_kernel?style=flat-square&label=Last%20Commit&logo=git" />
</a>
<img alt="License" src="https://img.shields.io/badge/License-GPL--2.0--only-111111?style=flat-square" />

<br/>

<img alt="Device" src="https://img.shields.io/badge/Device-OnePlus%2013%20(PJZ110%20%2F%20CPH2653%20%C2%B7%20sun)-111111?style=flat-square" />
<img alt="ROM" src="https://img.shields.io/badge/ROM-ColorOS%2017%20Global%20%2F%20CN%20(Android%2017)-111111?style=flat-square" />
<img alt="Kernel" src="https://img.shields.io/badge/Kernel-6.6.118%20(GKI%202.0)-111111?style=flat-square" />
<img alt="SUSFS" src="https://img.shields.io/badge/SUSFS-v2.4.0%20(CCTV18)-111111?style=flat-square" />

</div>

---

## Overview

A daily‑driver focused **Linux 6.6 GKI 2.0** kernel for the **OnePlus 13**
(`sun` / `SM8750`; CN `PJZ110` hardware, also run with converted Global firmware),
built entirely from GitHub Actions and targeting **ColorOS 17 (Android 17)** —
**Global** by default, CN by changing one input. The goal is a **stock‑like, stable, battery‑friendly
baseline** with modern root + SUSFS hiding — not a maxed‑out benchmark build.

Two root solutions are offered as separate build **lanes**, both sharing the same
CCTV18 OP13 source, toolchain and SUSFS tree:

| Lane | Workflow | Root solution | Manager APK | Pick it if… |
|---|---|---|---|---|
| **BakaSU** (Recommended) | `Build_ReSukiSU.yml` | [BakaSU](https://github.com/Baka-SU/BakaSU) (formerly ReSukiSU) | **BakaSU v1.0.0+** (UAPI 7) | you want the daily driver — the most tested lane, and what CCTV18 itself ships |
| **SukiSU Nova** | `Build SukiSU_Ultra.yml` | [SukiSU‑Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) (`builtin` branch; formerly SukiSU Ultra) | **SukiSU Nova v3.0.0+** (`com.sukisu.nova`, UAPI 6) | you want SukiSU with KPM support |

> [!IMPORTANT]
> **The manager APK must match the kernel's interface version (UAPI). The lanes differ.**
> - **BakaSU (UAPI 7, since v113):** install BakaSU manager **v1.0.0 or newer**. With
>   a v112 or older kernel this manager shows "kernel update required".
> - **SukiSU Nova (UAPI 6):** stays on the `builtin` branch on purpose. Nova's `main`
>   is already UAPI 7 but has no SUSFS, so we wait until `builtin` moves.
> - **SukiSU:** SukiSU Ultra was **renamed SukiSU Nova** upstream (new package
>   `com.sukisu.nova`, versions restart at v3.0.0). The old SukiSU Ultra v4.x
>   managers (`com.sukisu.ultra`) do **not** work with this kernel — install the
>   Nova manager and uninstall the old one.

> **About "android15" in the version string.** `uname -r` contains
> `android15-8` on **stock ColorOS 17 too** — it names the GKI kernel branch
> (`android15-6.6`), not the Android version. OnePlus ships the 6.6 GKI kernel on
> Android 17, so this is correct and must not be changed.

> **ReSukiSU is now BakaSU.** The project was renamed upstream; the workflow file
> keeps its old name (`Build_ReSukiSU.yml`) so existing Actions links and history
> keep working.

> **KernelSU‑Next lane is DEPRECATED** (archived at
> [`docs/deprecated/Build_KSUN.yml.deprecated`](./docs/deprecated/Build_KSUN.yml.deprecated)).
> See [`docs/deprecated/WHY_KSUN_DEPRECATED.md`](./docs/deprecated/WHY_KSUN_DEPRECATED.md).

> **Current build line: BakaSU `v118` · SukiSU Nova `v121`** — SUSFS v2.4.0,
> latest drivers, ColorOS 17 **Global** stock uname. See
> [`docs/RELEASE_v115_v112.md`](./docs/RELEASE_v115_v112.md).

---

## Build matrix

Both lanes are **manually triggered** (`workflow_dispatch`) and every upstream is
**pinned to a commit**, because unpinned upstreams have broken this project
several times.

| Component | Source | Pin |
|---|---|---|
| Kernel | `cctv18/android_kernel_common_oneplus_sm8750` @ `oneplus/sm8750_b_16.0.0_oneplus_13_6.6.118` | `2a4726b` (6.6.118) |
| SUSFS (both lanes) | `cctv18/susfs4oki` (`oki-android15-6.6`) | `a981a80` (v2.4.0 + 2026-12-20 fixes) |
| BakaSU driver | `Baka-SU/BakaSU` `main` | `e5445ab` |
| SukiSU Nova driver | `SukiSU-Nova/SukiSU-Nova` `builtin` | `4bec532` |
| Build assets | `cctv18/oppo_oplus_realme_sm8750` | `1f68e2c` |
| Baseband‑Guard | `cctv18/Baseband-guard` | `a5b57f1` |
| Packaging | [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3) scripts + ARM64 tools from [cctv18/AnyKernel3](https://github.com/cctv18/AnyKernel3) | `020dfec` + `091ee58` |
| Toolchain | CCTV18 prebuilt LLVM/Clang 18 (`r510928`) | release tag |

> **One SUSFS for both lanes again.** SUSFS v2.4.0 was rebased upstream onto
> 6.6.143, but it applies to this 6.6.118 source exactly like v2.3.0 did (only the
> known, handled `task_mmu.c` hunk). Both drivers were synced with it upstream.
> **Driver and SUSFS must be the same generation** — both workflows have a pairing
> guard that fails the build on a mismatch.

### Key inputs (set them when you press *Run workflow*)

| Input | What it does | Default |
|---|---|---|
| `profile` | `stock_daily` / `stock_plus` / `minimal_safe` / `debug_only` | `stock_daily` |
| `sukisu_ref` / `resukisu_ref` | Root driver commit (keep paired with `susfs_ref`) | pinned commit |
| `susfs_ref` | SUSFS commit | pinned commit |
| `SUSFS` | Enable CCTV18 SUSFS | On |
| `susfs_patch_policy` | `audited_cctv18` / `strict` / `native_cctv18` | `audited_cctv18` |
| `hook_mode` | Hook target (inline SUSFS vs. auto/test modes) | `inline_susfs` |
| `kpm_enable` | Kernel‑side KPM (SukiSU only; BakaSU has none) | SukiSU: on · BakaSU: off |
| `kernel_suffix` | Stock‑mimic `LOCALVERSION` (controls `uname -r`) | ColorOS 17 **Global** stock value |
| `kernel_name` | Display banner shown by the flasher | lane name |
| `zram_module` / `zram_comp` | Stock ZRAM module layout (`=m`, recovery‑safe) with LZ4 built in / preferred runtime compressor | On / `lz4` |
| `lz4_zram_patch` | Extra LZ4 ZRAM patch (touches kernel headers → KMI risk) | Off |
| `autofdo` | Optimise with Google's real-phone profile (AutoFDO). `Off` gives the same kernel as v115/v118 | On |
| `bbr` | TCP BBR (`On` = available, `Default` = default congestion control) | On |
| `proxy` | Netfilter extras (HL target/match, IP_SET) | On |
| `adios` / `rekernel` / `bbg` | ADIOS I/O scheduler / Re:Kernel / Baseband‑Guard | On |
| `fengchi` | FengChi/HMBIRD scheduler (experimental) | Off |
| `BUILD_USER` / `BUILD_HOST` | `/proc/version` identity | `kleaf` / `build-host` (stock GKI) |
| `clean_ccache` | Wipe ccache before building | false |

> **Match your ROM.** `kernel_suffix` defaults to ColorOS 17 **Global**
> (`CPH2653_17.0.0.102`): `android15-8-gc4127a25dcf3-ab15863337-4k`.
> For ColorOS 17 **CN** (`PJZ110_17.0.0.103`) use
> `android15-8-g9bc34d5b0c79-abogki537459655-4k`. Check yours on the stock kernel
> with `uname -r` (Settings → About → Version → Kernel version).

### Outputs

Each run uploads one artifact containing:

- `Image_OP13_…` — raw kernel image (+ `.sha256`)
- `AK3_OP13_…_FLASH_THIS.zip` — AnyKernel3 flashable ZIP (+ `.sha256`)
- `FEATURES.md` — what is on and off, read from the final config (also inside the zip)
- `_ox_debug/` — logs, final `.config`, patch audit and check results:
  - `pairing.txt` — must say `pairing: OK`
  - `susfs-config-audit.txt` — every requested SUSFS option is `=y`
  - `security-patches.txt` — security fixes applied (a fix that does not apply fails the build)
  - `vendor-symbols.txt` — every symbol OnePlus / Qualcomm modules need is exported

---

## Features

- **GKI 2.0** packaging as an AnyKernel3 flashable ZIP
- **Root:** BakaSU **or** SukiSU Nova (one per lane)
- **SUSFS v2.4.0** (CCTV18 `susfs4oki`) with inline hook — SUS path (with per‑UID
  filter) / mount / kstat / map, **priority‑UID filter**, `uname` spoof,
  cmdline/bootconfig spoof, open‑redirect (SUSFS logging is off to save battery).
  KSU/SUSFS symbol hiding is on in the Nova lane and off in the BakaSU lane, as
  BakaSU upstream does, because it breaks modules that look those symbols up
- **SELinux context hiding** — SUSFS v2.4.0's hooks, used through each driver's
  SUSFS path (verified in every build)
- **Stock‑mimic identity** — `uname -r` matches ColorOS 17 Global exactly (no
  trailing `+`), and `/proc/version` reports the stock `kleaf@build-host`
- **ADIOS** I/O scheduler (set as default), **Re:Kernel**, **Baseband‑Guard** LSM
  (protects modem/baseband partitions; `boot`, `init_boot` and `recovery` stay
  writable so kernels and custom recoveries can be flashed from Android)
- **ZRAM** as stock modules (keeps custom recovery bootable) with **LZ4** built in, **TCP BBR**, netfilter extras
- **Security fixes** on top of CCTV18's source: CVE‑2026‑43499 (rtmutex) and the
  6.6‑stable posix‑cpu‑timers use‑after‑free fix, plus reviewed 6.6‑stable backports
  in [`patches/security/`](./patches/security) (binder, eventpoll, timers, TCP, IPv6, firewall, VPN)
- **KPM** support on the SukiSU Nova lane (kernel support only — no modules bundled)

**Companion module:** **X1 Kernel Manager** (`ox_op13_kernel_manager`) — WebUI
for profiles, ZRAM, charging and live stats, plus the SUSFS privacy layer (path /
map / uname / mount hiding) and an attestation preflight. Runtime tuning lives in
the module rather than the kernel, to stay within GKI 2.0 KMI limits.

---

## Safety first

> ⚠️ Flashing kernels can cause **bootloops**, **soft‑bricks**, **data loss** and
> **instability**. You are responsible for what you flash. If you can't recover
> from a bootloop, **don't flash**.

**Back up before flashing.** Back up `boot` and `init_boot`
(and `vbmeta` if your setup uses it).

**If you bootloop:**
1. Reboot to recovery / fastboot.
2. Restore your `boot` / `init_boot` backup (or flash the stock `boot.img` for
   your exact ColorOS build).
3. Reboot.

---

## Install

1. Download the correct `AK3_OP13_…_FLASH_THIS.zip` from **Releases** (or the
   **Actions** run artifact).
2. The zip refuses to flash unless the phone runs a 6.6 kernel on SM8750 (`sun`).
   If X1 Kernel Manager is not installed it also adds a small module,
   `op13_ram_expansion_fix`, that restores RAM Expansion under root. Disable it in
   your root manager if you do not want it; later flashes keep that choice.
3. Flash it with a kernel flasher or your root manager's AnyKernel3 flasher.
4. Reboot.
5. Install the matching manager APK — **BakaSU:** BakaSU manager
   v1.0.0+ (UAPI 7) · **SukiSU:** **SukiSU Nova v3.0.0+** (`com.sukisu.nova`).
6. Update your SUSFS userspace (module / `ksu_susfs`) to one built for **SUSFS
   v2.4.0**, so the new filters are configurable.
7. Optional: install **X1 Kernel Manager**.

> Switching lanes (e.g. SukiSU → BakaSU)? Reinstall your SUSFS/manager modules
> afterwards to clear stale state.

---

## Verify after flashing

```sh
# Stock-mimic uname — should end in "-4k" with no trailing "+"
uname -r
# expected (Global): 6.6.118-android15-8-gc4127a25dcf3-ab15863337-4k

# SUSFS kernel options
su -c 'zcat /proc/config.gz | grep -E "^CONFIG_KSU_SUSFS(_SUS_PATH|_SUS_MOUNT|_SUS_KSTAT|_SUS_MAP|_SPOOF_UNAME|_PRIORITY_UID_FILTER)?="'

# ADIOS scheduler, Re:Kernel, Baseband-Guard
su -c 'zcat /proc/config.gz | grep -E "^CONFIG_(MQ_IOSCHED_ADIOS|REKERNEL|BBG)="'

# ZRAM + active compressor
su -c 'cat /sys/block/zram0/comp_algorithm 2>/dev/null; cat /proc/swaps'

# SukiSU lane: manager crowned early in boot
su -c 'dmesg | grep -E "scanning manager|Crowning manager"'
```

---

## Troubleshooting

- **`su` fails in Termux/adb with `cannot execute: required file not found`, but
  apps still get root** — driver and SUSFS are from different generations. Use
  the pinned defaults; check `_ox_debug/pairing.txt`.
- **Manager says root is unavailable / App Profile writes fail** — the manager's
  UAPI does not match the kernel's (BakaSU 7, Nova 6). BakaSU: use manager
  v1.0.0+ with a v113+ kernel. SukiSU:
  install **SukiSU Nova v3.0.0+**; the old SukiSU Ultra v4.x managers do not work.
- **SukiSU: "Failed to grant Root!" until the manager is restarted** — fixed in
  v114 (early manager scan at post‑fs‑data). Update the kernel.
- **SUSFS module "operation not supported" / `0x555e1`** — reinstall the SUSFS
  module after flashing; if you had a different one before, uninstall it, reboot,
  then install the correct one.
- **Custom recovery (e.g. AERA) hangs at the boot logo** — fixed in v112/v115:
  ZRAM is a module again, like stock. AERA has no kernel of its own and boots on
  the kernel in `boot`. Enter recovery from the bootloader menu when testing, so a
  hang never leaves a "boot to recovery" flag behind.
- **ZRAM** — check `/proc/swaps` and `/sys/block/zram0/comp_algorithm`; set LZ4
  with X1 Kernel Manager if ColorOS chose something else.
- **Bootloop** — restore `boot` / `init_boot`, return to the `stock_daily`
  profile and re‑introduce options one at a time.
- **TEE / Soter attestation flagged by a detector** — expected on an unlocked
  bootloader. The secure world learns the boot state from the boot chain; no
  kernel or module can change that.

---

## Build it yourself

Open **Actions → pick a lane → Run workflow**, choose your inputs, and download
the artifact when it finishes. Start from `stock_daily` + inline SUSFS with
the pinned refs, then experiment from a fork. If you change a root ref, change
`susfs_ref` with it — the pairing guard will stop a mismatched build.

### Maintenance utilities
- **Clean Caches** (`Clean Caches.yml`) — purge `ccache-*` Actions caches.
- **Cleanup CCache** (`clean-up.yml`) — bulk cache/run cleanup with filters.
- **Upstream Watch** (`upstream-watch.yml`) — weekly check of our pins against
  BakaSU, Nova, SUSFS and the kernel source. The run fails when something new needs a decision.
- **Lint Workflows** (`lint.yml`) — actionlint + yamllint on every workflow change.

### Portable composite action (advanced)
`action.yml` is a separate, **device‑agnostic** builder that syncs sources with
Google's `repo` tool (`manifest.xml`), pulls AnyKernel3/`kernel_patches` from
TheWildJames + SUSFS from `simonpunk/susfs4ksu`, and applies a broad OnePlus
patch set. It is intended for forks/other devices and is **not** what the OP13
release lanes above use. See `docs/REVIEW.md`.

---

## Credits

[@cctv18](https://github.com/cctv18) ·
[BakaSU](https://github.com/Baka-SU) ·
[SukiSU‑Nova (formerly SukiSU‑Ultra)](https://github.com/SukiSU-Nova) ·
[@simonpunk (SUSFS)](https://gitlab.com/simonpunk/susfs4ksu) ·
[@osm0sis (AnyKernel3)](https://github.com/osm0sis) ·
[@mrcxlinux](https://github.com/mrcxlinux) ·
[@WildKernels / @TheWildJames](https://github.com/WildKernels) ·
[KernelSU‑Next](https://github.com/KernelSU-Next) (former lane)

---

## License

Distributed under **GPL‑2.0‑only** (see [`LICENSE`](./LICENSE)), matching the
upstream Linux kernel and SUSFS sources this project builds on. Build glue and
workflows are covered by the same license. Bundled third‑party components
(AnyKernel3, root solutions, CCTV18 patches) remain under their own upstream
licenses — follow those where applicable.
