# SPDX-License-Identifier: MIT
from collections import namedtuple
import inspect
Point = namedtuple('Point', 'x y', defaults=[5])
print(inspect.signature(Point.__new__), Point.__new__.__defaults__)
print(Point.__new__.__builtins__)
Point.__new__.__defaults__ = (7,)
print(Point(1), Point(x=2))
