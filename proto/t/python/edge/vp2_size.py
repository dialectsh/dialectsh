# SPDX-License-Identifier: MIT
import sys
from collections import deque


class Plain:
    pass


class Slotted:
    __slots__ = ("a", "b")


class Custom:
    def __sizeof__(self):
        return 42


for x in (None, False, 1, -(2**65), 1.5, "a", "é", "🐍", b"xx", bytearray(b"abc"),
          (), (1, 2), [], [1, 2], {}, {"one": 1}, {1: 2}, {1, 2}, range(3),
          object(), Plain(), Slotted(), Custom(), deque(), deque(range(64))):
    print(sys.getsizeof(x))

Custom.__sizeof__ = lambda self: None
print(sys.getsizeof(object=Custom(), default="unknown"))
Custom.__sizeof__ = lambda self: -1
try:
    sys.getsizeof(Custom(), 0)
except ValueError as exc:
    print(exc)
