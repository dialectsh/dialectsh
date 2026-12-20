# SPDX-License-Identifier: MIT
class Attrs(dict):
    def __getitem__(self, key):
        raise AssertionError
    def __setitem__(self, key, value):
        raise AssertionError

class Item:
    pass

a = Item()
attrs = Attrs(name="ok")
a.__dict__ = attrs
a.flag = False
print(a.name, a.flag, attrs is vars(a), list(attrs))
del a.flag
a.__dict__ = {1: "not an attribute", "v": 2}
print(a.v, vars(a))
try:
    a.__dict__ = []
except TypeError:
    print("dict only")

def f():
    pass

f.attr = 7
print(vars(f), f.__doc__)
vars(f)["attr"] = 4
print(f.attr)
del f.attr
print(vars(f))

class A:
    __slots__ = "first"

class B:
    __slots__ = "second"

for bases, decl in [((A, B), {}), ((A, list), {}), ((int,), {"__slots__": "foo"}),
                    ((Item,), {"__slots__": "__dict__"}), ((), {"__slots__": (1,)}),
                    ((), {"__slots__": "bad-key"}), ((), {"__slots__": "x", "x": None})]:
    try:
        type("Rejected", bases, decl)
    except Exception as exc:
        print(type(exc).__name__)
