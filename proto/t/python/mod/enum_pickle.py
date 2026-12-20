# SPDX-License-Identifier: MIT
import pickle
from enum import Enum, IntEnum, Flag

class Color(Enum):
    red = crimson = "red"

class Count(IntEnum):
    one = 1

class Bits(Flag):
    a = 1
    b = 2

for item in (Color.crimson, Count.one, Bits.a | Bits.b):
    for protocol in range(pickle.HIGHEST_PROTOCOL + 1):
        print(pickle.loads(pickle.dumps(item, protocol)) is item)
