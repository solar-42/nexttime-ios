#!/usr/bin/env python3
"""Rebuild the public checkout's geometric placeholder assets (Python stdlib only).

Copyright 2026 Solar42. SPDX-License-Identifier: Apache-2.0
These are not the NextTime App Store brand artwork.
"""
from pathlib import Path
import struct
import zlib

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "ios/NextTime/App/Assets.xcassets"

def png(size, avatar=False):
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            u, v = x / size, y / size
            if avatar:
                foreground = (u - .5) ** 2 + (v - .35) ** 2 < .105 ** 2 or (
                    .23 < u < .77 and .52 < v < .80 and (u-.5)**2+((v-.78)*.8)**2 < .27**2)
            else:
                foreground = (.22 < u < .32 and .22 < v < .78) or (
                    .68 < u < .78 and .22 < v < .78) or (
                    .30 < u < .70 and abs(v - (.22 + (u-.30)*1.4)) < .065)
            rows.extend((242, 231, 207) if foreground else (37, 57, 67))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(bytes(rows), 9)) + chunk(b"IEND", b""))

if __name__ == "__main__":
    for relative, size, avatar in [
        ("AppIcon.appiconset/AppIcon.png", 1024, False),
        ("NextTimeBrand.imageset/NextTimeBrand.png", 1024, False),
        ("Solar42Avatar.imageset/solar42.png", 512, True),
    ]:
        destination = ASSETS / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(png(size, avatar))
        print(destination.relative_to(ROOT))
