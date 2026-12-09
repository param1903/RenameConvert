#!/usr/bin/env python3
"""Builds the privacy test fixture: a JPEG that really carries a camera's personal metadata.

    python3 Tests/make_gps_fixture.py <out.jpg>

Why it is generated instead of committed: the fixture used to be a real Nikon photograph from a
public sample set that carries **no licence**, so it could not be redistributed in a public
repository. This script writes the same kind of file from scratch — a gradient picture, then a
hand-built EXIF APP1 block spliced in before the first scan segment — so the repository ships no
third-party photograph at all.

What it carries, and why each tag is there:

* `Make` / `Model` / `Artist` / `DateTime` / `DateTimeOriginal` — the "describes the photographer"
  group that `+privacy` must remove, and whose absence the suite asserts.
* `ExposureTime` / `FNumber` — the "describes the photograph" group that `+privacy` must keep, so
  a scrub that simply blanks everything is caught.
* `GPSLatitude` / `GPSLongitude` (+ refs, altitude, date stamp) — the clearest personal tag, and
  the one the WebP/AVIF/BMP/ICO container checks look for.

ImageMagick's `-set exif:…` does not persist most tags on a JPEG in the macOS/Homebrew build, so
the block is written by hand. Offsets are computed from the assembled layout; nothing is guessed.
"""

import struct
import subprocess
import sys
import tempfile
import os

ASCII, BYTE, LONG, RATIONAL = 2, 1, 4, 5

TIFF_BASE = 8  # "II" + version + IFD0 offset


def rational(numerator, denominator=1):
    return struct.pack("<II", numerator, denominator)


def rat3(pairs):
    return b"".join(rational(n, d) for n, d in pairs)


def ascii_(text):
    return text.encode("ascii", "replace") + b"\0"


def build_ifd(entries):
    """entries: [(tag, type, count, value_bytes)] in ascending tag order.

    Returns (table, overflow) where overflow is [(position_of_the_offset_field, blob)] — the
    caller patches those four bytes once it knows where the data will land.
    """
    table = struct.pack("<H", len(entries))
    overflow = []
    for tag, typ, count, value in entries:
        if len(value) <= 4:
            table += struct.pack("<HHI", tag, typ, count) + value.ljust(4, b"\0")
        else:
            overflow.append((len(table) + 8, value))
            table += struct.pack("<HHI", tag, typ, count) + b"\0\0\0\0"
    table += b"\0\0\0\0"  # no IFD1 (no thumbnail)
    return table, overflow


def exif_payload():
    # Values that are longer than four bytes live after all three IFDs, so their positions are
    # known only once every table has been laid out. Two passes: sizes, then real offsets.
    def tables(exif_ifd_pointer, gps_ifd_pointer):
        ifd0 = [
            (0x010F, ASCII, len(ascii_("NIKON CORPORATION")), ascii_("NIKON CORPORATION")),
            (0x0110, ASCII, len(ascii_("COOLPIX S200")), ascii_("COOLPIX S200")),
            (0x0132, ASCII, len(ascii_("2008:10:23 14:27:07")), ascii_("2008:10:23 14:27:07")),
            (0x013B, ASCII, len(ascii_("A. Photographer")), ascii_("A. Photographer")),
            (0x8769, LONG, 1, struct.pack("<I", exif_ifd_pointer)),
            (0x8825, LONG, 1, struct.pack("<I", gps_ifd_pointer)),
        ]
        exif = [
            (0x829A, RATIONAL, 1, rational(1, 60)),           # ExposureTime, kept by +privacy
            (0x829D, RATIONAL, 1, rational(28, 10)),          # FNumber, kept by +privacy
            (0x9003, ASCII, len(ascii_("2008:10:23 14:27:07")), ascii_("2008:10:23 14:27:07")),
            (0x9004, ASCII, len(ascii_("2008:10:23 14:27:08")), ascii_("2008:10:23 14:27:08")),
        ]
        gps = [
            (0x0001, ASCII, 2, b"N\0"),
            (0x0002, RATIONAL, 3, rat3([(43, 1), (28, 1), (2814, 100)])),
            (0x0003, ASCII, 2, b"E\0"),
            (0x0004, RATIONAL, 3, rat3([(11, 1), (53, 1), (6456, 100)])),
            (0x0005, BYTE, 1, b"\0"),
            (0x0006, RATIONAL, 1, rational(1024, 1)),
            (0x0007, RATIONAL, 3, rat3([(14, 1), (27, 1), (7, 1)])),
            (0x001D, ASCII, len(ascii_("2008:10:23")), ascii_("2008:10:23")),
        ]
        return build_ifd(ifd0), build_ifd(exif), build_ifd(gps)

    ifd0, exif, gps = tables(0, 0)

    # Every table comes first, then all their out-of-line values, so a table's position depends
    # only on the tables before it — never on its own values. Two passes: sizes, then real offsets.
    exif_at = TIFF_BASE + len(ifd0[0])
    gps_at = exif_at + len(exif[0])
    data_at = gps_at + len(gps[0])

    ifd0, exif, gps = tables(exif_at, gps_at)

    cursor = data_at
    tables_out = []
    for table, overflow in (ifd0, exif, gps):
        for offset_field, blob in overflow:
            table = table[:offset_field] + struct.pack("<I", cursor) + table[offset_field + 4:]
            cursor += len(blob)
        tables_out.append(table)
    data = b"".join(blob for _, blob in ifd0[1] + exif[1] + gps[1])

    tiff = (b"II" + struct.pack("<HI", 42, TIFF_BASE) + b"".join(tables_out) + data)
    return b"Exif\0\0" + tiff


def make_picture(out):
    """A 640×480 gradient with words on it, so OCR and thumbnail checks also have something."""
    font = next((p for p in (
        "/System/Library/Fonts/Supplemental/Arial.ttf",
        "/System/Library/Fonts/Supplemental/Helvetica.ttf",
        "/System/Library/Fonts/Helvetica.ttc",
    ) if os.path.exists(p)), "")
    annotate = ["-font", font] if font else []
    subprocess.run(
        ["magick", "-size", "640x480", "gradient:#1e3c72-#f7971e"]
        + annotate
        + ["-gravity", "center", "-pointsize", "40", "-fill", "white",
           "-annotate", "+0+0", "RenameConvert", "-quality", "88", out],
        check=True, capture_output=True,
    )


def main():
    if len(sys.argv) != 2:
        print("usage: make_gps_fixture.py <out.jpg>", file=sys.stderr)
        return 2
    out = sys.argv[1]
    with tempfile.TemporaryDirectory() as scratch:
        plain = os.path.join(scratch, "plain.jpg")
        make_picture(plain)
        jpeg = open(plain, "rb").read()
    if jpeg[:2] != b"\xff\xd8":
        print("✗ ImageMagick did not write a JPEG", file=sys.stderr)
        return 1
    payload = exif_payload()
    app1 = b"\xff\xe1" + struct.pack(">H", len(payload) + 2) + payload
    with open(out, "wb") as handle:
        handle.write(jpeg[:2] + app1 + jpeg[2:])
    print("✓ wrote %s (%d bytes) with camera, date and GPS metadata" % (out, os.path.getsize(out)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
