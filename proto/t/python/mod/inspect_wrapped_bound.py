# SPDX-License-Identifier: MIT
from inspect import signature
from functools import wraps

class Point:
    @classmethod
    def __signature__(cls):
        return "(x, y=0)"

    def draw(self, color):
        pass

@wraps(Point().draw)
def render(*args, **kw):
    pass

print(signature(Point), signature(render))
Point.__signature__ = "(z, /)"
print(signature(Point))
