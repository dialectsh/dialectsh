# SPDX-License-Identifier: MIT
import io

raw = io.BytesIO(b"abc\ndef\n")
with io.BufferedReader(raw, 3) as f:
    print(f.read(1), f.tell(), f.readline(), list(f))
print(raw.closed)
raw = io.BytesIO(b"abcdef")
with io.BufferedRandom(raw, 4) as f:
    print(f.read(2), f.tell())
    f.write(b"X")
    print(f.seek(0), f.read())
try:
    io.BufferedRandom(io.BytesIO(), buffer_size=0)
except ValueError:
    print("bad size")
