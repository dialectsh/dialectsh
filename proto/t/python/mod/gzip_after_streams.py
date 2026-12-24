# SPDX-License-Identifier: MIT
# What stands after a compressed stream: padding, another stream, other bytes, a part of a stream, damage. For bz2 and
# xz more is in ../smoke/streams_damaged_later.py, where CPython loses data.
import bz2
import gzip
import io
import lzma
import tarfile

FIRST, SECOND = b"first text " * 30, bytes(range(256)) * 3


def text(read):
    try:
        return len(read())
    except Exception as e:
        return type(e).__name__


def pieces(module, data):
    f = module.open(io.BytesIO(data))
    return b"".join(iter(lambda: f.read(7), b""))


def show(module, name, data):
    print(module.__name__, name, text(lambda: module.decompress(data)), text(lambda: module.open(io.BytesIO(data)).read()),
          text(lambda: pieces(module, data)))


for module in gzip, bz2, lzma:
    a, b = module.compress(FIRST), module.compress(SECOND)
    show(module, "two streams", a + b)
    show(module, "an empty stream between", a + module.compress(b"") + b)
    show(module, "zeros before", bytes(4) + a)
    if module is gzip:
        show(module, "other bytes", a + b"other bytes that are no stream")
    for n in 3, 6, 12:
        show(module, "a part of a stream, %d bytes" % n, a + b[:n])
    show(module, "a stream without its end", a + b[:-1])
    damaged = bytearray(a + b)
    damaged[len(a) // 2] ^= 16
    show(module, "damage in the first stream", bytes(damaged))
for n in 1, 4, 8, 8192, 20000:
    for module in gzip, bz2:
        show(module, "%d zeros" % n, module.compress(FIRST) + bytes(n))
    show(gzip, "a stream after %d zeros" % n, gzip.compress(FIRST) + bytes(n) + gzip.compress(SECOND))
    show(gzip, "other bytes after %d zeros" % n, gzip.compress(FIRST) + bytes(n) + b"other")
for place, name in (-20, "data"), (-8, "checksum"), (-4, "size"), (0, "magic"), (2, "method"):
    damaged = bytearray(gzip.compress(SECOND))
    damaged[place] ^= 6
    show(gzip, "damage in a later member: " + name, gzip.compress(FIRST) + bytes(damaged))

out = io.BytesIO()
with tarfile.open(fileobj=out, mode="w:gz") as t:
    info = tarfile.TarInfo("name")
    info.size = len(FIRST)
    t.addfile(info, io.BytesIO(FIRST))
for mode in "r:gz", "r:*":
    with tarfile.open(fileobj=io.BytesIO(out.getvalue() + bytes(512)), mode=mode) as t:
        print("tar", mode, t.getnames(), len(t.extractfile("name").read()))

# Damage inside a compressed archive is tarfile's own error, whatever the module below it says.
data = bytes((i * i >> 3) % 251 for i in range(9000))
out = io.BytesIO()
with tarfile.open(fileobj=out, mode="w:gz") as t:
    info = tarfile.TarInfo("name")
    info.size = len(data)
    t.addfile(info, io.BytesIO(data))
for place in 10, 12, 20, 40:
    damaged = bytearray(out.getvalue())
    damaged[place] ^= 255
    for mode in "r", "r:gz", "r|gz", "r|*":
        try:
            with tarfile.open(fileobj=io.BytesIO(damaged), mode=mode) as t:
                print("damaged tar", place, mode, [len(t.extractfile(m).read()) for m in t])
        except Exception as e:
            print("damaged tar", place, mode, type(e).__name__)
