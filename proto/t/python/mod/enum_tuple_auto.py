# SPDX-License-Identifier: MIT
from enum import Enum, auto
from collections import namedtuple
Pair = namedtuple("Pair", "code name")
class Tag(Enum):
    A = auto(), auto()
    B = Pair(auto(), "b")
print(Tag.A.value, Tag.B.value)
class Point(tuple, Enum):
    ORIGIN = 0, 0
print(Point.ORIGIN == (0, 0))
try:
    class Late(Enum):
        A = auto()
        def _generate_next_value_(*args):
            return 7
except TypeError:
    print("late")
