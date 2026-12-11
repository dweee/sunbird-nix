# Sunbird's mark (the dashboard's sun from upstream's scripts/sunbird-macos.sh),
# rendered with the standard library only, so it needs no AppKit, WindowServer
# or image libraries. Used for the macOS .icns and the Linux hicolor icons.
import math, struct, sys, zlib

# usage: sunbird-icon.py OUT.png [SIZE]
size = int(sys.argv[2]) if len(sys.argv) > 2 else 1024
center = size / 2.0
unit = (size / 32.0) * 0.86
rings = [
    (14.0 * unit, (0x1E, 0x1F, 0x22)),
    (12.0 * unit, (0xF5, 0x9E, 0x0B)),
    (5.0 * unit, (0xFF, 0xF3, 0xB0)),
]

raw = bytearray()
for y in range(size):
    raw.append(0)
    dy = (y + 0.5) - center
    dy2 = dy * dy
    for x in range(size):
        dx = (x + 0.5) - center
        d = math.sqrt(dx * dx + dy2)
        r = g = b = a = 0.0
        for radius, (cr, cg, cb) in rings:
            cov = max(0.0, min(1.0, radius + 0.5 - d))
            if cov > 0.0:
                inv = 1.0 - cov
                r = cr * cov + r * inv
                g = cg * cov + g * inv
                b = cb * cov + b * inv
                a = cov + a * inv
        if a > 0.0:
            raw.extend((
                int(min(255, round(r / a))),
                int(min(255, round(g / a))),
                int(min(255, round(b / a))),
                int(min(255, round(a * 255.0))),
            ))
        else:
            raw.extend((0, 0, 0, 0))

def chunk(tag, data):
    return (
        struct.pack(">I", len(data))
        + tag
        + data
        + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    )

ihdr = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
png = (
    b"\x89PNG\r\n\x1a\n"
    + chunk(b"IHDR", ihdr)
    + chunk(b"IDAT", zlib.compress(bytes(raw), 6))
    + chunk(b"IEND", b"")
)
with open(sys.argv[1], "wb") as fh:
    fh.write(png)
