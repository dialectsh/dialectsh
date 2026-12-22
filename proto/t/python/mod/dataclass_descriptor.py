# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field

class Value:
    def __set_name__(self, owner, name):
        self.key = "_" + name
    def __get__(self, obj, owner):
        if obj is None:
            return 7
        return getattr(obj, self.key, 0)
    def __set__(self, obj, value):
        setattr(obj, self.key, value)

@dataclass
class Entry:
    size: int = Value()
    count: int = field(default=Value(), init=False)

print(Entry(), Entry(2))
