# SPDX-License-Identifier: MIT
"""Buffered line iteration: mixed reads, subclasses, CR, non-ASCII."""
import io, os, tempfile
with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, "f")
    with open(p, "wb") as f:
        f.write(b"a\nb\r\nc\rd\n\xc3\xa9\ne")
    with open(p) as f:
        print(list(f))
    with open(p, newline="") as f:
        print(list(f))
    with open(p) as f:
        it = iter(f)
        print(next(it), f.read(2), next(it), f.readline())
    with open(p, "w") as f:
        f.write("".join("row %d\n" % i for i in range(5)))
    with open(p) as f:
        out = []
        for line in f:
            out.append(line)
            if line == "row 1\n":
                f.readline()
        print(out)
    class Up(io.TextIOWrapper):
        pass
    with open(p, "r+") as f:
        for line in f:
            break
        print(repr(line))
        f.write("END")
    with open(p, "rb") as f:
        print(f.read())
    with open(p) as f:
        n = 0
        for line in f:
            n += 1
        print(n, repr(f.readline()))
