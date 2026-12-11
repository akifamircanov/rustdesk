"""Build the A-SERVICE Windows icon from its vector mark."""

import math
import struct
import zlib
from pathlib import Path


MARK = [(4, 40), (19, 6), (27, 6), (43, 42), (34, 42), (23, 17), (13, 39)]
SWASH = [(9, 29), (4, 37), (5, 41), (13, 40), (27, 34), (46, 24),
         (36, 33), (20, 43), (7, 46), (1, 44), (1, 39)]


def contains(points, x, y):
    inside = False
    for (ax, ay), (bx, by) in zip(points, points[1:] + points[:1]):
        if (ay > y) != (by > y) and x < ax + (bx - ax) * (y - ay) / (by - ay):
            inside = not inside
    return inside


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(
        ">I", zlib.crc32(kind + data)
    )


def render(size):
    rows = bytearray()
    for row in range(size):
        rows.append(0)
        for col in range(size):
            samples = 0
            for dy in (0.25, 0.75):
                for dx in (0.25, 0.75):
                    x = 48 * (col + dx) / size
                    y = 48 * (row + dy) / size
                    samples += contains(MARK, x, y) or contains(SWASH, x, y)
            fraction = (row + col) / (2 * size)
            rows.extend((255 - math.floor(63 * fraction),
                         229 - math.floor(102 * fraction),
                         157 - math.floor(131 * fraction),
                         round(samples * 255 / 4)))
    header = struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header)
            + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b""))


def main():
    sizes = (16, 32, 48, 256)
    directory = bytearray(struct.pack("<HHH", 0, 1, len(sizes)))
    payload = bytearray()
    offset = 6 + 16 * len(sizes)
    for size in sizes:
        image = render(size)
        directory.extend(struct.pack("<BBBBHHII", size % 256, size % 256,
                                     0, 0, 1, 32, len(image), offset))
        payload.extend(image)
        offset += len(image)

    root = Path(__file__).resolve().parents[2]
    for target in ("res/icon.ico", "flutter/windows/runner/resources/app_icon.ico"):
        (root / target).write_bytes(directory + payload)


if __name__ == "__main__":
    main()
