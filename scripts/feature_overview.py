#!/usr/bin/env python3
"""Write an on/off table of kernel features from the FINAL .config.

usage: feature_overview.py <.config> <out.md> <lane name> <version> [security-patches.txt]
Everything is read from what was actually built, not from the requested inputs.
"""
import re
import sys
from pathlib import Path

cfg = dict(re.findall(r"^CONFIG_(\w+)=(.*)$", Path(sys.argv[1]).read_text(), re.M))
out, lane, version = Path(sys.argv[2]), sys.argv[3], sys.argv[4]
sec = Path(sys.argv[5]).read_text().splitlines() if len(sys.argv) > 5 and Path(sys.argv[5]).exists() else []

GROUPS = [
    ("Root", [
        ("KernelSU driver", "KSU", ""),
        ("SUSFS inline hooks", "KSU_SUSFS", "replaces tracepoint, manual and kprobes hooks"),
        ("Tracepoint hook", "KSU_TRACEPOINT_HOOK", ""),
        ("KPM (KernelPatch modules)", "KPM", "Nova only; no modules bundled"),
    ]),
    ("SUSFS hiding", [
        ("Hide paths", "KSU_SUSFS_SUS_PATH", ""),
        ("Hide mounts", "KSU_SUSFS_SUS_MOUNT", ""),
        ("Hide memory maps", "KSU_SUSFS_SUS_MAP", ""),
        ("Spoof file stats", "KSU_SUSFS_SUS_KSTAT", ""),
        ("Spoof uname", "KSU_SUSFS_SPOOF_UNAME", ""),
        ("Spoof cmdline / bootconfig", "KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG", ""),
        ("Open redirect", "KSU_SUSFS_OPEN_REDIRECT", ""),
        ("Priority UID filter", "KSU_SUSFS_PRIORITY_UID_FILTER", "hides root apps from priority probes"),
        ("Hide KSU/SUSFS symbols", "KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS", "off on BakaSU: it breaks some modules"),
        ("SUSFS logging", "KSU_SUSFS_ENABLE_LOG", "off saves battery"),
    ]),
    ("Protection", [
        ("Baseband Guard", "BBG", "blocks writes to modem partitions"),
        ("Baseband Guard blocks boot", "BBG_BLOCK_BOOT", "off so kernels can be flashed"),
        ("Baseband Guard blocks recovery", "BBG_BLOCK_RECOVERY", "off so AERA can be installed"),
        ("Control-flow integrity (CFI)", "CFI_CLANG", "stock"),
        ("Shadow call stack", "SHADOW_CALL_STACK", "stock"),
    ]),
    ("Memory and storage", [
        ("ZRAM", "ZRAM", "module like stock; needed for recovery"),
        ("LZ4", "CRYPTO_LZ4", "chosen at runtime"),
        ("ADIOS I/O scheduler", "MQ_IOSCHED_ADIOS", ""),
        ("ADIOS as default", "MQ_IOSCHED_DEFAULT_ADIOS", ""),
    ]),
    ("Network", [
        ("TCP BBR", "TCP_CONG_BBR", "available"),
        ("BBR as default", "DEFAULT_BBR", ""),
        ("IP sets", "IP_SET", "for firewall and ad-block modules"),
        ("TTL / HL change", "NETFILTER_XT_TARGET_HL", ""),
        ("IPv6 NAT", "IP6_NF_NAT", ""),
    ]),
    ("Other", [
        ("Re:Kernel", "REKERNEL", "for Freezer / NoActive"),
        ("AutoFDO", "AUTOFDO_CLANG", "tuned with Google's real-phone profile"),
        ("ThinLTO", "LTO_CLANG_THIN", ""),
        ("Optimised for speed (-O2)", "CC_OPTIMIZE_FOR_PERFORMANCE", ""),
    ]),
]

lines = [f"# {lane} {version}: kernel features", ""]
on, off = [], []
for title, rows in GROUPS:
    lines += [f"## {title}", "", "| Feature | State | Note |", "|---|---|---|"]
    for name, sym, note in rows:
        val = cfg.get(sym)
        state = {"y": "✅ on", "m": "✅ module"}.get(val, "❌ off")
        (on if val in ("y", "m") else off).append(name)
        lines.append(f"| {name} | {state} | {note} |")
    lines.append("")
if sec:
    lines += [f"## Extra security fixes ({len(sec)})", ""] + [f"- {s}" for s in sec] + [""]
lines += ["Not in Linux 6.6: NTSYNC, -O3 option.", ""]
out.write_text("\n".join(lines), encoding="utf-8")
print(f"::notice title=features on::{', '.join(on)}")
print(f"::notice title=features off::{', '.join(off)}")
print(f"::notice title=security fixes::{len(sec)}")
