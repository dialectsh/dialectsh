# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field
import pickle

@dataclass(slots=True, frozen=True)
class Point:
    x: int
    y: int = field(init=False, default=7)

@dataclass(slots=True, frozen=True, weakref_slot=True)
class Marker(Point):
    label: str = "here"

m = Marker(4)
print(Point.__slots__, Marker.__slots__, hasattr(m, "__dict__"))
print(m.__getstate__())
for p in (0, 5):
    print(pickle.loads(pickle.dumps(m, p)))
