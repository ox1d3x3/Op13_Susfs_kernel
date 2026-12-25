#!/usr/bin/env python3
"""One hash over every code section of an ELF object (vmlinux.o).

Build time, stamp and addresses are not part of it, so two builds from the same
source and options give the same value, with or without the compiler cache."""
import hashlib, mmap, struct, sys

with open(sys.argv[1], "rb") as f:
    m = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
if m[:6] != b"\x7fELF\x02\x01":
    sys.exit("not a 64-bit little-endian ELF file")
off, = struct.unpack_from("<Q", m, 0x28)
size, num, stridx = struct.unpack_from("<HHH", m, 0x3A)
first = struct.unpack_from("<IIQQQQIIQQ", m, off)
num = num or first[5]                      # more than 65279 sections
stridx = first[6] if stridx == 0xFFFF else stridx
names = struct.unpack_from("<IIQQQQIIQQ", m, off + stridx * size)[4]
h, count, total = hashlib.sha256(), 0, 0
for i in range(num):
    name, kind, flags, _, start, length, *_ = struct.unpack_from("<IIQQQQIIQQ", m, off + i * size)
    if kind != 1 or not flags & 4 or not length:   # PROGBITS, executable
        continue
    label = m[names + name:m.find(b"\0", names + name)]
    h.update(label + b"\0" + struct.pack("<Q", length) + m[start:start + length])
    count, total = count + 1, total + length
if not count:
    sys.exit("no code sections found")
print(h.hexdigest()[:16], count, total)
