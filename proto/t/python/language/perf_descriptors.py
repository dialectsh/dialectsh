# SPDX-License-Identifier: MIT
"""Data descriptors and properties win over the instance dict; non-data ones lose."""
class P:
    @property
    def v(self):
        return "prop"
p = P()
p.__dict__["v"] = "dict"
print(p.v)
class D:
    def __get__(self, obj, cls):
        return "data"
    def __set__(self, obj, val):
        obj.__dict__["seen"] = val
class N:
    def __get__(self, obj, cls):
        return "nondata"
class C:
    d = D()
    n = N()
c = C()
c.__dict__["d"] = "dict-d"
c.__dict__["n"] = "dict-n"
print(c.d, c.n)
c.d = 7
print(c.seen, c.d)
del c.__dict__["n"]
print(c.n)
out = []
for i in range(3):
    out.append(c.n)
    if i == 0:
        C.n = property(lambda self: "late-prop")
print(out)
class Late:
    pass
o = Late()
o.attr = "inst"
print(o.attr)
Late.attr = property(lambda self: "class-prop")
print(o.attr)
