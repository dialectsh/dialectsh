# SPDX-License-Identifier: MIT
# Reads, peeks and seeks in all three directions, in one stream and in several, against the plain data.
import bz2
import gzip
import io
import lzma
import random

r = random.Random(9)
PARTS = [bytes(r.randrange(256) for _ in range(n)) for n in (3000, 70000, 1, 0, 20000)]
DATA = b"".join(PARTS)
for module in gzip, bz2, lzma:
    for name, packed in ("one", module.compress(DATA)), ("several", b"".join(module.compress(p) for p in PARTS)):
        wrong = 0
        for _ in range(1 if module is lzma else 2):
            f, plain = module.open(io.BytesIO(packed)), io.BytesIO(DATA)
            for _ in range(25 if module is lzma else 60):
                n = r.choice((0, 1, 12, 100, 8192, r.randrange(len(DATA))))
                step = r.choice((lambda f: f.read(n), lambda f: f.readline(), lambda f: f.seek(n), lambda f: f.seek(-n, 2),
                                 lambda f: f.seek(min(n, len(DATA) - f.tell()), 1), lambda f: f.seek(-min(n, f.tell()), 1)))
                expected = step(plain)
                wrong += step(f) != expected or f.tell() != plain.tell()
                ahead = f.peek(5)
                wrong += not DATA.startswith(ahead, plain.tell()) or not ahead and plain.tell() < len(DATA)
        print(module.__name__, name, wrong)
f = gzip.open(io.BytesIO(gzip.compress(DATA)))
f.read(100)
print(f.seek(-12, 2) == len(DATA) - 12, f.read() == DATA[-12:])

# Thousands of streams in one file need no more memory than one.
for module in gzip, bz2, lzma:
    f = module.open(io.BytesIO(module.compress(b"a") * 3000))
    print(module.__name__, len(f.read()), len(module.decompress(module.compress(b"") * 3000)))
