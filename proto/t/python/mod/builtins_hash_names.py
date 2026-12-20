# SPDX-License-Identifier: MIT
from array import array
from collections import deque

class Sub(deque):
    pass

for obj in (array("i"), deque(), Sub()):
    try:
        hash(obj)
    except TypeError as exc:
        print(exc)
