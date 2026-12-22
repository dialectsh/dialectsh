# SPDX-License-Identifier: MIT
import zlib

for window in (-15, 15, 31):
    text = b"abc" * 2048
    block = zlib.compress(text, wbits=window)
    d = zlib.decompressobj(window)
    first = d.decompress(block, 73)
    print(len(first), bool(d.unconsumed_tail), d.eof)
    clone = d.copy()
    print(first + clone.flush() == text, clone.eof)
    parts = [first]
    while not d.eof:
        more = d.decompress(d.unconsumed_tail, 73)
        assert more
        parts.append(more)
    print(b"".join(parts) == text, d.flush())
