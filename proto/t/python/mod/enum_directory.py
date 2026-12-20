# SPDX-License-Identifier: MIT
from enum import Enum, IntEnum

class Color(Enum):
    red = crimson = 1
    def paint(self): pass

class Count(IntEnum):
    one = 1

print(dir(Color))
print(dir(Color.red))
print("bit_length" in dir(Count), Count._member_type_ is int)
