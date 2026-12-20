# SPDX-License-Identifier: MIT
class Left:
    def __eq__(self, other):
        print("left equality")
        return 2


class Right:
    def __ne__(self, other):
        print("right inequality")
        return 5


class Deferred(Left):
    def __eq__(self, other):
        print("deferred equality")
        return NotImplemented


class Explicit(Left):
    def __ne__(self, other):
        return NotImplemented


x, y = Left(), Right()
print(x != y, y != x, Deferred() != y, Explicit() != Explicit())
assert repr(x) == f"<__main__.Left object at {hex(id(x))}>"
assert repr(y) == f"<__main__.Right object at {hex(id(y))}>"
print(repr(x) == str(x), repr(x) != repr(y))


class DerivedMeta(type):
    pass


for first, second in [(type, tuple), (list, DerivedMeta), (DerivedMeta, int)]:
    try:
        class Conflict(first, second):
            pass
    except TypeError:
        print(first.__name__, second.__name__)
    else:
        raise AssertionError
