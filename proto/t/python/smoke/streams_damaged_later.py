# SPDX-License-Identifier: MIT
# Damage in a later bzip2 or xz stream is an error, also in its first bytes, and zero bytes between streams are padding.
# CPython takes what does not begin as a stream for the end: it ends without an error, and the data after it is lost.
# Other bytes are an error after an xz stream, and are ignored after a bzip2 stream, as bzip2 does.
import bz2
import io
import lzma

FIRST, SECOND = b"first text " * 30, bytes(range(256)) * 3


def text(read):
    try:
        return len(read())
    except (OSError, EOFError, ValueError, lzma.LZMAError) as e:
        return type(e).__name__


def show(module, name, data):
    print(module.__name__, name, text(lambda: module.decompress(data)), text(lambda: module.open(io.BytesIO(data)).read()))


for module in bz2, lzma:
    a, b = module.compress(FIRST), module.compress(SECOND)
    show(module, "other bytes", a + b"other bytes that are no stream")
    show(module, "one other byte", a + b"x")
    for place in 0, 1, 2, 8, len(b) // 2, len(b) - 3:
        damaged = bytearray(a + b)
        damaged[len(a) + place] ^= 4
        show(module, "damage in the second stream", bytes(damaged))
    for n in 1, 2, 4:
        show(module, "%d zeros at the beginning of the second stream" % n, a + bytes(n) + b[n:])
a, b = bz2.compress(FIRST), bz2.compress(SECOND)
for n in 1, 4, 8191, 20000:
    show(bz2, "%d zeros" % n, a + bytes(n))
    show(bz2, "a stream after %d zeros" % n, a + bytes(n) + b)
    show(bz2, "other bytes after %d zeros" % n, a + bytes(n) + b"other")
a, b = lzma.compress(FIRST), lzma.compress(SECOND)
for n in 4, 8, 8188, 20000:
    show(lzma, "%d zeros" % n, a + bytes(n))
    show(lzma, "a stream after %d zeros" % n, a + bytes(n) + b)
for n in 1, 6, 8191:
    show(lzma, "%d zeros" % n, a + bytes(n))
    show(lzma, "a stream after %d zeros" % n, a + bytes(n) + b)
