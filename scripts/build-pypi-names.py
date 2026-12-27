#!/usr/bin/env python3
"""Refresh the offline prefix suggestions from PyPI's public Simple API.

Run manually before a release. Pass a local, uncompressed copy of the HTML
index to rebuild from a snapshot. No package files or descriptions are used.
"""

import gzip
import re
import struct
import sys
import urllib.request
import zlib
from collections import defaultdict
from pathlib import Path

ALPHABET = b"-0123456789abcdefghijklmnopqrstuvwxyz"
TARGET = Path(__file__).resolve().parents[1] / "Pythilo/Resources/PyPINames.bin"
LINK = re.compile(rb'<a href="/simple/([a-z0-9][a-z0-9-]{0,198}[a-z0-9])/"')


def build(stream):
    groups = defaultdict(list)
    complete = False
    for line in stream:
        if match := LINK.search(line):
            name = match[1]
            groups[name[:2]].append(name[2:])
        if b"</html>" in line:
            complete = True
    count = sum(map(len, groups.values()))
    if not complete or count < 900_000:
        raise ValueError(f"Unexpected PyPI index format or incomplete download ({count:,} names)")
    # Each entry is a raw DEFLATE stream, sorted by the normalized name.
    # A query inflates just the group for its first two ASCII characters.
    groups_count = len(ALPHABET) ** 2
    output = bytearray(b"PYN1" + bytes(4 * (groups_count + 1)))
    for i in range(groups_count):
        struct.pack_into("<I", output, 4 + 4 * i, len(output))
        first, second = divmod(i, len(ALPHABET))
        suffixes = groups.get(bytes((ALPHABET[first], ALPHABET[second])))
        if suffixes:
            raw = b"\n" + b"\n".join(sorted(suffixes)) + b"\n"
            if len(raw) > 2 * 1024 * 1024:
                raise ValueError("Prefix group exceeds the app's decompression limit")
            output += struct.pack("<I", len(raw))
            output += zlib.compress(raw, level=9, wbits=-15)
    struct.pack_into("<I", output, 4 + 4 * groups_count, len(output))
    temporary = TARGET.with_suffix(".tmp")
    temporary.write_bytes(output)
    temporary.replace(TARGET)
    print(f"{count:,} names in {len(output):,} bytes: {TARGET.name}")


if __name__ == "__main__":
    if len(sys.argv) == 2:
        with open(sys.argv[1], "rb") as source:
            build(source)
    else:
        request = urllib.request.Request("https://pypi.org/simple/", headers={
            "Accept": "application/vnd.pypi.simple.v1+html", "Accept-Encoding": "gzip",
            "User-Agent": "Pythilo package index builder (https://pythilo.com)",
        })
        with urllib.request.urlopen(request, timeout=60) as response:
            build(gzip.GzipFile(fileobj=response) if response.headers.get("Content-Encoding") == "gzip" else response)
