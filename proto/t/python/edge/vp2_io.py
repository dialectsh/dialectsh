# SPDX-License-Identifier: MIT
import inspect
from io import BytesIO

print(inspect.signature(BytesIO.readlines), "flush" in BytesIO.__dict__)


class Size(int):
    def __index__(self):
        raise AssertionError


class BadSize:
    def __index__(self):
        raise AssertionError


for n in [False, Size(2), 3, None, BadSize(), 1 << 64]:
    f = BytesIO(b"a\nb\nc\n")
    try:
        print(f.readlines(n))
    except (TypeError, OverflowError) as exc:
        print(exc)
    print(f.tell())
    f.close()
    try:
        f.readlines(n)
    except ValueError as exc:
        print(exc)
