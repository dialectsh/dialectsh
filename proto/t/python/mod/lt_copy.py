# SPDX-License-Identifier: MIT
from copy import replace
from collections import namedtuple
from dataclasses import dataclass
@dataclass
class Box:
    n: int
print(replace(Box(3), n=0))
print(replace(namedtuple("Pair", "x y")(1,2), y=False))
