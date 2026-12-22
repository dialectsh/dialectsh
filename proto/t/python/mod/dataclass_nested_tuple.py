# SPDX-License-Identifier: MIT
from collections import namedtuple
from dataclasses import dataclass, astuple, asdict

Pair = namedtuple("Pair", "left right")

@dataclass
class Box:
    value: object

b = Box(Pair(Box(1), Box(2)))
print(asdict(b))
print(astuple(b))
