# SPDX-License-Identifier: MIT
from enum import Enum

class Display:
    def __str__(self):
        return self.label()

    def label(self):
        return self.name.lower()

class Page(Display, Enum):
    HOME = 10

print(Page.HOME.label(), Page.HOME.value, Page._member_type_)
print(str(Page.HOME))

class Point(Enum):
    ORIGIN = (0, 0)
    def __init__(self, x, y):
        self.coords = [x, y]

print(Point.ORIGIN.coords)
