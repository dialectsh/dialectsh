# SPDX-License-Identifier: MIT
"""Direct dict access must respect dict subclasses with __missing__ or __getitem__."""
class Miss(dict):
    def __missing__(self, key):
        return "missing:" + key
m = Miss(a=1)
print(m["a"], m["b"], "b" in m)
class Get(dict):
    def __getitem__(self, key):
        return "get:" + key
gd = Get(a=1)
print(gd["a"], gd.get("a"))
code = "def f():\n    return x\nr = [f(), f()]\n"
ns = Miss(__builtins__=__builtins__)
try:
    exec(code, ns)
    print(ns["r"])
except NameError as e:
    print("NameError")
loc = Miss()
exec("y = z", {}, loc)
print(loc["y"])
class K:
    pass
k = K()
k.__dict__ = Miss(v=2)
print(k.v)
try:
    print(k.nothere)
except AttributeError:
    print("AttributeError")
d = {"k": 1}
print([d["k"] for _ in range(2)])
class Key(str):
    def __hash__(self):
        return hash(str(self))
    def __eq__(self, other):
        return str(self) == str(other)
d2 = {Key("a"): 1}
print(d2["a"], d2[Key("a")])
