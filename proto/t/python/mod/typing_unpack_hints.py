# SPDX-License-Identifier: MIT
from typing import ClassVar, List, NamedTuple, get_type_hints

class Pair(NamedTuple):
    x: int
    y: str

def sample(*args: "*tuple[int, str]"): pass
print(get_type_hints(sample))
print(get_type_hints(Pair.__new__))

class Bad:
    xs: List["ClassVar[int]"]

try:
    get_type_hints(Bad)
except TypeError:
    print("nested qualifier")
