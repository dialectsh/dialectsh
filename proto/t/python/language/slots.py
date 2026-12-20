# SPDX-License-Identifier: MIT
class Point:
    __slots__ = ["y", "__label", "x"]
    __match_args__ = ("x", "y")

    def __init__(self):
        self.x, self.y, self.__label = 1, False, "point"

    @property
    def label(self):
        return self.__label

p = Point()
print(list(vars(Point)))
print(Point.x, Point.x.__objclass__ is Point, Point.x.__qualname__, Point.x.__doc__)
print(hasattr(p, "__dict__"), p.label, Point.y.__get__(p))
match p:
    case Point(a, b):
        print(a, b)
Point.x.__delete__(p)
print(hasattr(p, "x"))
Point.x.__set__(p, None)
print(p.x)
for fn in (lambda: vars(p), lambda: setattr(p, "z", 8), lambda: Point.x.__get__(1)):
    try:
        fn()
    except Exception as e:
        print(type(e).__name__)

class Colored(Point):
    __slots__ = {"x": "second x", "__dict__": None}

c = Colored()
Point.x.__set__(c, 20)
c.__dict__.update(x=99, extra=5)
print(c.x, Point.x.__get__(c), c.extra, vars(c))
del c.x
print(hasattr(c, "x"), c.__dict__["x"])

class Derived(Point):
    pass

d = Derived()
d.flag = False
print(d.flag, d.__weakref__, vars(d) is d.__dict__)
del d.flag
print(vars(d))
d.__dict__ = {"color": "blue"}
saved = vars(d)
del d.__dict__
print(hasattr(d, "color"), saved, vars(d), saved is vars(d))

class Empty:
    __slots__ = ()

class Mixed(Point, Empty):
    __slots__ = ("t",)

m = Mixed()
m.t = 9
print(m.x, m.t, hasattr(m, "__dict__"))

class Seq(list):
    __slots__ = "flag"

s = Seq([4, 5])
s.flag = False
print(s, s.flag, hasattr(s, "__dict__"))
