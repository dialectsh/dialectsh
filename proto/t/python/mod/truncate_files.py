# SPDX-License-Identifier: MIT
# truncate() of files and descriptors: what it returns, the position afterwards, what stays in the file, and what a
# descriptor without the right to write answers.
import io, os, tempfile
work = tempfile.TemporaryDirectory()
os.chdir(work.name)
def show(what, fn):
    try:
        r = fn()
    except Exception as e:
        r = (type(e).__name__, getattr(e, "errno", None), str(e))
    print(what, "->", r)
def content():
    with open("f", "rb") as g:
        return g.read()
def fresh(b=b"0123456789\n" * 3):
    with open("f", "wb") as g:
        g.write(b)
for size in ((), (None,), (5,), (0,), (40,), (-1,), (1.5,)):
    for mode in ("r", "rb", "w", "wb", "a", "ab", "r+", "r+b", "w+", "a+b"):
        fresh()
        with open("f", mode) as f:
            show((mode, size), lambda: (f.truncate(*size), f.tell()))
        print(content()[:12], len(content()))
print("# after a write")
for mode in ("r+", "r+b", "w+", "a", "ab"):
    fresh()
    with open("f", mode) as f:
        f.write(b"xyz" if "b" in mode else "xyz")
        show(mode, lambda: (f.truncate(), f.tell()))
    print(content())
print("# with data read ahead")
for mode in ("r+", "r+b"):
    fresh()
    with open("f", mode) as f:
        f.read(2)
        show(mode, lambda: (f.truncate(4), f.tell(), f.read(), f.tell()))
        f.seek(1)
        f.read(1)
        show(mode, lambda: (f.truncate(), f.tell(), f.read()))
    print(content())
    fresh(b"l1\nl22\n" * 5000)
    with open("f", mode) as f:
        f.readline()
        show(mode, lambda: (f.truncate(20000), f.tell(), len(f.read()), f.tell()))
        show(mode, lambda: (f.seek(9), f.truncate(), f.tell()))
    print(content())
print("# unbuffered, wrapped, closed")
fresh()
with open("f", "r+b", 0) as f:
    f.read(3)
    show("raw", lambda: (f.truncate(), f.tell()))
print(content())
fresh()
with io.BufferedWriter(io.FileIO("f", "r+")) as f:
    f.write(b"AB")
    show("BufferedWriter", lambda: (f.truncate(), f.tell()))
print(content())
fresh()
with io.BufferedRandom(io.FileIO("f", "r+")) as f:
    f.read(4)
    show("BufferedRandom", lambda: (f.truncate(), f.tell(), f.truncate(7), f.read()))
print(content())
show("BufferedReader", lambda: io.BufferedReader(io.FileIO("f", "r")).truncate(1))
with io.TextIOWrapper(open("f", "r+b"), "utf-16-le") as f:
    show("TextIOWrapper", lambda: (f.write("ab"), f.truncate(), f.tell()))
print(content())
show("closed", lambda: f.truncate(0))
for cls, v in ((io.BytesIO, b"abcdef"), (io.StringIO, "abcdef")):
    f = cls(v)
    f.seek(3)
    for n in ((2,), (), (50,), (None,)):
        show((cls.__name__, n), lambda: (f.truncate(*n), f.tell(), f.getvalue()))
print("# descriptors: only one open for writing changes the file")
R, W, RW, A = os.O_RDONLY, os.O_WRONLY, os.O_RDWR, os.O_APPEND
for flags in (R, W, RW, W | A):
    for mode in ("wb", "w", "r+", "r+b", "ab"):
        for n in (0, 9, 99):
            fresh()
            fd = os.open("f", flags)
            def cut():
                with os.fdopen(fd, mode) as g:
                    return g.truncate(n)
            show((flags, mode, n), cut)
            print(len(content()))
for flags in (R, W, RW, W | A):
    fresh()
    fd = os.open("f", flags)
    show(("os.ftruncate", flags), lambda: os.ftruncate(fd, 4))
    show(("os.truncate", flags), lambda: os.truncate(fd, 2))
    os.close(fd)
    print(content())
show("closed", lambda: os.ftruncate(fd, 0))
show("-1", lambda: os.ftruncate(-1, 0))
fresh()
fd = os.open("f", RW)
copy = os.dup(fd)
with os.fdopen(copy, "wb") as f:
    show("dup", lambda: f.truncate(4))
show("negative", lambda: os.ftruncate(fd, -1))
show("float", lambda: os.ftruncate(fd, 1.0))
os.close(fd)
print(content())
r, w = os.pipe()
with os.fdopen(w, "wb") as f:
    show("pipe", lambda: f.truncate(0))
os.close(r)
with open("/dev/null", "wb") as f:
    show("/dev/null", lambda: f.truncate(0))
print("# names")
os.mkfifo("p")
for a in (("f", 3), ("f", 20), ("f", -1), ("none", 0), (".", 0), ("p", 0), (b"f", 1)):
    fresh()
    show(a, lambda: os.truncate(*a))
    print(len(content()))
print("# temporary files, and a hole instead of written zeros")
with tempfile.TemporaryFile() as f:
    f.write(b"abcdef")
    show("TemporaryFile", lambda: (f.truncate(3), f.tell(), f.seek(0), f.read(), f.truncate(8), f.read()))
for limit in (0, 4):
    with tempfile.SpooledTemporaryFile(limit) as f:
        f.write(b"abcdef")
        show("spooled", lambda: (f.truncate(3), f.tell(), f.seek(0), f.read()))
# (more than 16 MiB to keep)
with open("f", "r+b") as f:
    show("extended", lambda: f.truncate(1 << 33))
    print(os.path.getsize("f"), os.stat("f").st_blocks < 1000)
    show("cut", lambda: f.truncate(1 << 25))
print(os.path.getsize("f"))
print("supports_fd", os.truncate in os.supports_fd)
