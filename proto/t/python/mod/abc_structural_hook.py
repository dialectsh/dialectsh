# SPDX-License-Identifier: MIT
from abc import ABC

class Drawable(ABC):
    @classmethod
    def __subclasshook__(cls, other):
        if hasattr(other, "draw"):
            return True
        return NotImplemented

class Cursor:
    def draw(self):
        pass

class Window(Drawable):
    pass

print(isinstance(Cursor(), Window), issubclass(Window, Drawable))
print(issubclass(tuple, Drawable))
