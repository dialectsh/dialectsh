# SPDX-License-Identifier: MIT
"""__slots__ classes on the default allocation path."""
class S:
    __slots__ = ("a", "b")
    def __init__(self, a):
        self.a = a
s = S(1)
print(s.a, hasattr(s, "b"), hasattr(s, "__dict__"))
try:
    s.c = 3
except AttributeError as e:
    print("AttributeError")
try:
    s.b
except AttributeError:
    print("unset b")
s.b = 2
print([S(i).a for i in range(3)], s.b)
class T(S):
    pass
t = T(5)
t.extra = 6
print(t.a, t.extra)
class New:
    def __new__(cls, *args):
        o = object.__new__(cls)
        o.made = args
        return o
    def __init__(self, x):
        self.x = x
print([New(i).made for i in range(2)], New(4).x)
class Other:
    def __new__(cls, x):
        return x * 2
print(Other(3), Other("ab"))
class Init:
    def __init__(self, x):
        self.x = x
Init.__init__ = lambda self, x: setattr(self, "x", -x)
print(Init(3).x)
