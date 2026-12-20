# SPDX-License-Identifier: MIT
import sys, io, fileinput
old = sys.stdin
try:
    sys.stdin = io.BytesIO(b"data")
    with fileinput.FileInput("-", mode="rb") as src:
        print(list(src))
finally:
    sys.stdin = old
