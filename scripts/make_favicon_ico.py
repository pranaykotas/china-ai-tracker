#!/usr/bin/env python3
"""Wrap images/favicon-32.png as images/favicon.ico.

Browsers, and several link-preview scrapers, request /favicon.ico at the
document root before reading any markup. Quarto's `favicon:` key only emits a
<link rel="icon"> tag, so without this file that request 404s and the site
serves a 28 KB HTML error page in place of a 0.5 KB icon.

ICO is a container: a 6-byte header, one 16-byte directory entry per image,
then the image payloads. Every browser in use accepts a PNG payload, so the
32 px PNG is embedded whole rather than converted to a BMP bitmap. That keeps
this dependency-free — no Pillow, no ImageMagick — which matters because the
icons are generated locally and committed, exactly like the social cards, and
CI installs neither.

Run: .venv/bin/python scripts/make_favicon_ico.py
"""
import struct
import sys
from pathlib import Path

SRC = Path("images/favicon-32.png")
OUT = Path("favicon.ico")


def main() -> int:
    if not SRC.exists():
        sys.stderr.write(
            f"{SRC} is missing — run Rscript scripts/make_favicon.R first\n")
        return 1

    png = SRC.read_bytes()
    if png[:8] != b"\x89PNG\r\n\x1a\n":
        sys.stderr.write(f"{SRC} is not a PNG\n")
        return 1

    # Dimensions live in the IHDR chunk, bytes 16..24. Read them rather than
    # trusting the filename: a mismatch between the directory entry and the
    # payload is the one corruption this format invites.
    width, height = struct.unpack(">II", png[16:24])
    if width > 256 or height > 256:
        sys.stderr.write(f"{SRC} is {width}x{height}; ICO caps at 256\n")
        return 1

    header = struct.pack("<HHH", 0, 1, 1)          # reserved, type 1 = icon, count
    entry = struct.pack(
        "<BBBBHHII",
        width % 256,    # 0 means 256 in this field
        height % 256,
        0,              # palette size; 0 for a true-colour image
        0,              # reserved
        1,              # colour planes
        32,             # bits per pixel
        len(png),
        6 + 16,         # payload offset: past the header and this one entry
    )
    OUT.write_bytes(header + entry + png)
    print(f"Wrote {OUT} ({width}x{height}, {len(png) + 22} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
