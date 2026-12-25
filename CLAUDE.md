# Working on this repo

OnePlus 13 (SM8750, 6.6.118 GKI) kernel with SUSFS, in two lanes, plus the X1 Kernel Manager module.

- Build both: `scripts/ci.sh build <branch>`, then `scripts/ci.sh wait <branch>`. It prints one line per kernel:
  zip, sha256, code fingerprint, time, cache hits. Read job logs only when a build fails.
- The two workflows are ~1900 lines each and mostly the same. `grep` for the step name and edit both; do not read them whole.
  - BakaSU: `.github/workflows/Build_ReSukiSU.yml` · Nova: `.github/workflows/Build SukiSU_Ultra.yml`
- Work on one branch (`next`) so the compiler cache is reused. After a release, build once on `main`.
- Same code fingerprint = same kernel code, whatever the build time or stamp.
- Module: source in `module/`, tests `sh module/tests/run.sh`, zip `module/build.sh <dir>`. Bump `module/module.prop`.
- Security backports: `patches/security/batch-*`. They may not edit a file SUSFS edits (CI checks).
- Version labels: `OX_VERSION` in each workflow, and four places in `README.md`.

Never change without a reason and a phone test: ZRAM/ZSMALLOC stay `=m`, `android_vh_mm_get_zone_mark` stays,
Baseband Guard does not block boot/recovery (all three keep custom recovery working), no kernel header or
struct changes, no lost SUSFS option.
