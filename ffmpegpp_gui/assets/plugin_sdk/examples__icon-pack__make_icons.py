#!/usr/bin/env python3
"""Generate the tiny SDK settings icon without downloading binary assets."""
from pathlib import Path
import struct
import zlib


def icon_png():
    def chunk(kind, data):
        return (struct.pack(">I", len(data)) + kind + data +
                struct.pack(">I", zlib.crc32(kind + data)))
    width = height = 16
    rows = []
    for y in range(height):
        row = bytearray([0])
        for x in range(width):
            # A compact blue tile with a white plus; no external image library.
            white = (6 <= x <= 9 and 3 <= y <= 12) or (3 <= x <= 12 and 6 <= y <= 9)
            row.extend((255, 255, 255, 255) if white else (56, 112, 184, 255))
        rows.append(row)
    return (b"\x89PNG\r\n\x1a\n" +
            chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) +
            chunk(b"IDAT", zlib.compress(b"".join(rows), 9)) + chunk(b"IEND", b""))


if __name__ == "__main__":
    target = Path(__file__).resolve().parent / "icons" / "settings.png"
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(icon_png())
    print("Generated:", target)
