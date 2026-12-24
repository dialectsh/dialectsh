# SPDX-License-Identifier: MIT
# io.StringIO and io.BytesIO: random calls give what CPython gives (mod/io_memory.out: its line for each hundred
# streams), and a write costs the length of what it writes, not that of the stream (this took over half a minute)
import hashlib
import io
import random
import time

r = random.Random(15)
words = ["a", "bc", "é", "日本", "😀x", "\n", "\r\n", "\r", "line\n", "", "\0", "x" * 40, "ab\ncd\né"]


def pick(xs):
    return xs[int(r.random() * len(xs))]


def num(n):
    return int(r.random() * n)


def step(f, binary):
    op = num(17)

    def w():
        t = pick(words)
        return t.encode() if binary else t

    if op < 6:
        return "w", f.write(w())
    if op == 6:
        return "t", f.tell()
    if op == 7:
        return "s", f.seek(num(120))
    if op == 8:
        return "e", f.seek(0, 2)
    if op == 9:
        return "r", f.read(num(9))
    if op == 10:
        return "l", f.readline()
    if op == 11:
        return "R", f.read()
    if op == 12:
        return "T", f.truncate(num(130))
    if op == 13:
        return "U", f.truncate()
    if op == 14:
        return "v", f.getvalue()
    if op == 15:
        if binary:
            k = num(3)
            if k == 0:
                with f.getbuffer() as b:
                    if len(b):
                        b[num(len(b))] = 65
                    try:
                        f.write(b"zz")
                    except BufferError:
                        return "B", bytes(b)
                    return "b", bytes(b)
            if k == 1:
                b = bytearray(num(6))
                return "i", f.readinto(b), bytes(b)
            return "L", f.readlines(num(20))
        k = num(3)
        if k == 0:
            return "n", f.newlines
        if k == 1:
            g = io.StringIO()
            g.__setstate__(f.__getstate__())
            return "g", g.getvalue(), g.tell(), g.read(3), g.write("q"), g.getvalue()
        return "L", f.readlines()
    return "m", f.writelines([w(), w()])


digest = hashlib.sha256()
for i in range(600):
    binary = r.random() < .4
    init = pick(words) * num(3)
    nl = pick(["\n", None, "", "\r", "\r\n"])
    f = io.BytesIO(init.encode()) if binary else io.StringIO(init, newline=nl)
    log = []
    for k in range(num(40)):
        x = step(f, binary)
        log.append(x)
    log.append((f.tell(), f.getvalue()))
    digest.update(repr((binary, nl, log)).encode())
    if i % 100 == 99:
        print(i + 1, digest.hexdigest()[:16])

for cls, piece in (io.StringIO, "é2345678\n"), (io.BytesIO, b"12345678\n"):
    begin = time.monotonic()
    f = cls()
    for i in range(50000):
        f.write(piece)
        f.tell()
    f.seek(0)
    for i in range(50000):
        f.write(piece)
    print(cls.__name__, len(f.getvalue()), "quick" if time.monotonic() - begin < 15 else "slow")
