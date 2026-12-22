#!/usr/bin/env python3
"""Compare the pinned upstream commits with their branch heads.

Writes a Markdown report and prints "drift=", "urgent=" for GitHub Actions.
Nothing is updated automatically: pins stay a deliberate choice.
"""
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

WF = Path(".github/workflows")
BAKA = (WF / "Build_ReSukiSU.yml").read_text(encoding="utf-8")
NOVA = (WF / "Build SukiSU_Ultra.yml").read_text(encoding="utf-8")
SHA = r"([0-9a-f]{40})"


def pin(text, pattern, what):
    m = re.search(pattern, text, re.S)
    if not m:
        sys.exit(f"::error::pin not found in workflow: {what}")
    return m.group(1)


def heads(repo):
    out = subprocess.run(
        ["git", "ls-remote", "--heads", f"https://github.com/{repo}"],
        check=True, capture_output=True, text=True, timeout=120).stdout
    return {ref.removeprefix("refs/heads/"): sha
            for sha, ref in (line.split("\t") for line in out.splitlines())}


def uapi(repo, ref):
    """Kernel interface version a driver commit speaks, or None if unreadable."""
    for path in ("uapi/supercall.h", "kernel/include/uapi/supercall.h"):
        url = f"https://raw.githubusercontent.com/{repo}/{ref}/{path}"
        try:
            text = urllib.request.urlopen(url, timeout=30).read().decode()
        except urllib.error.HTTPError as e:
            if e.code == 404:
                continue
            raise
        m = re.search(r"KERNEL_SU_UAPI_VERSION\s*[,=]?\s*(\d+)", text)
        if m:
            return int(m.group(1))
    return None


susfs_b = pin(BAKA, rf"\n      susfs_ref:.*?default: \"{SHA}\"", "susfs (BakaSU)")
susfs_n = pin(NOVA, rf"\n      susfs_ref:.*?default: \"{SHA}\"", "susfs (Nova)")
baka = pin(BAKA, rf"RESUKISU_SETUP_REF: \"{SHA}\"", "BakaSU")
nova = pin(NOVA, rf"SUKISU_SETUP_REF: \"{SHA}\"", "Nova")
rows = [
    ("BakaSU driver", "Baka-SU/BakaSU", "main", baka),
    ("SukiSU Nova driver", "SukiSU-Nova/SukiSU-Nova", "builtin", nova),
    ("SUSFS (BakaSU lane)", "cctv18/susfs4oki", "oki-android15-6.6", susfs_b),
    ("SUSFS (Nova lane)", "cctv18/susfs4oki", "oki-android15-6.6", susfs_n),
    ("Kernel source", "cctv18/android_kernel_common_oneplus_sm8750",
     pin(BAKA, r"CCTV18_KERNEL_REF: (\S+)", "kernel branch"),
     pin(BAKA, rf"CCTV18_KERNEL_COMMIT: \"{SHA}\"", "kernel")),
    ("Baseband Guard", "cctv18/Baseband-guard", "master",
     pin(BAKA, rf"BBG_SHA=\"{SHA}\"", "Baseband Guard")),
]

table, urgent, moved = [], [], 0
for name, repo, branch, pinned in rows:
    head = heads(repo).get(branch)
    if head is None:
        urgent.append(f"{name}: branch `{branch}` no longer exists in {repo}.")
        table.append(f"| {name} | `{pinned[:7]}` | branch gone | |")
    elif head == pinned:
        table.append(f"| {name} | `{pinned[:7]}` | up to date | |")
    else:
        moved += 1
        link = f"https://github.com/{repo}/compare/{pinned[:10]}...{head[:10]}"
        table.append(f"| {name} | `{pinned[:7]}` | `{head[:7]}` | [changes]({link}) |")

# A manager only works with a kernel that speaks the same UAPI version.
for name, repo, branch, pinned in (rows[0], ("SukiSU Nova driver", rows[1][1], "main", nova)):
    ours, theirs = uapi(repo, pinned), uapi(repo, branch)
    if ours is None or theirs is None:
        urgent.append(f"{name}: UAPI version could not be read (ours {ours}, `{branch}` {theirs}).")
    elif ours != theirs:
        urgent.append(f"{name}: we ship UAPI {ours}, `{branch}` is on UAPI {theirs}. "
                      "New managers may report \"kernel update required\".")

report = ["Weekly comparison of our pins with upstream. Pins are never changed automatically.", ""]
report += ["## Needs a decision", ""] + [f"- {u}" for u in urgent] + [""] if urgent else []
report += ["## Pins", "", "| Component | Our pin | Upstream | |", "|---|---|---|---|", *table, ""]
Path(sys.argv[1]).write_text("\n".join(report), encoding="utf-8")
Path(sys.argv[2]).write_text("\n".join(urgent), encoding="utf-8")
print(f"drift={'true' if moved or urgent else 'false'}")
