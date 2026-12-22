# SPDX-License-Identifier: MIT
import enum

class Descriptor:
    def __set__(self, obj, val):
        pass

class Mark(enum.Enum):
    _single = 1
    __hidden = 2
    __custom__ = 3
    field = Descriptor()

print([m.name for m in Mark])
for name in ("_x_", "__x__", "_Mark__hidden", "___"):
    print(enum._is_sunder(name), enum._is_dunder(name), enum._is_private("Mark", name))
print(enum._is_descriptor(Descriptor()))
