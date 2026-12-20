# SPDX-License-Identifier: MIT
"""Instance and module dictionaries change under the direct name-access path."""
import sys
class A:
    def who(self):
        return "A"
class B:
    def who(self):
        return "B"
def run():
    o = A()
    out = []
    for i in range(3):
        out.append(o.who())
        if i == 0:
            o.__class__ = B
        if i == 1:
            o.__dict__["who"] = lambda: "dict"
    o.__dict__ = {"who": lambda: "new dict"}
    out.append(o.who())
    vars(o).clear()
    out.append(o.who())
    return out
print(run())
mod = sys.modules[__name__]
value = "first"
def read_mod():
    return [mod.value, value]
print(read_mod())
mod.__dict__["value"] = "second"
print(read_mod())
setattr(mod, "value", "third")
print(read_mod())
del mod.value
try:
    read_mod()
except (AttributeError, NameError) as e:
    print(type(e).__name__)
class Weird:
    pass
w = Weird()
w.__dict__[1] = "int key"
w.__dict__["n"] = 1
print(w.n, sorted(map(str, w.__dict__)))
class Prop:
    def __init__(self):
        self.__dict__["p"] = "shadow"
    p = property(lambda self: "property", lambda self, v: None)
def read_prop(x):
    return [x.p for _ in range(2)]
print(read_prop(Prop()))
