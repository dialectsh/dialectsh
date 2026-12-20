# SPDX-License-Identifier: MIT
import io
import sys

print(io.open is open)
for stream in (io.StringIO("éa\nb"), io.BytesIO(b"ab\nc")):
    with stream as f:
        print(f.getvalue(), f.read(1), f.tell(), f.readlines())
        print(f.seek(1), f.truncate(), f.getvalue(), f.closed)
    print(f.closed)
    try:
        f.read()
    except ValueError:
        print("closed")
for nl in (None, "", "\r", "\n", "\r\n"):
    text = io.StringIO(newline=nl)
    print(text.write("a\rb\r\nc\nd"), repr(text.getvalue()))
    text.seek(0)
    print(list(text))
b = io.BytesIO()
b.writelines([b"abc", b"d"])
b.seek(-2, 2)
b.write(b"z")
print(b.tell(), b.getvalue())
saved = sys.stdout
sys.stdout = io.StringIO()
print(1, 2, sep=":", flush=True)
saved.write(sys.stdout.getvalue())
sys.stdout = saved
with open(__file__, encoding="UTF-8") as f:
    print(f.name == __file__, f.mode, f.readline().strip(), f.tell())
    try:
        f.write("a")
    except io.UnsupportedOperation:
        print("read only")
with open(__file__, "rb") as f:
    print(f.read(3), f.seek(0), next(f))
for path in (__file__ + "/missing", ".", __file__ + ".absent"):
    try:
        open(path)
    except OSError as e:
        print(type(e).__name__, e.errno, e.filename == path)
