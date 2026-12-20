# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field
@dataclass(frozen=True)
class Item:
    name: str
    other: int = field(hash=False)
print(hash(Item("a", 1)) == hash(Item("a", 2)))
try:
    @dataclass
    class Child(Item): pass
except TypeError:
    print("mixed")
