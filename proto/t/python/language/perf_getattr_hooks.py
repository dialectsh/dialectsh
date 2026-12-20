# SPDX-License-Identifier: MIT
"""__getattr__ and __getattribute__ on the attribute fast path."""
class G:
    def __init__(self):
        self.real = 1
    def __getattr__(self, name):
        return "missing:" + name
g = G()
print([g.real, g.other, g.real])
g.__dict__["other"] = 5
print(g.other)
class H:
    def __init__(self):
        self.x = 1
    def __getattribute__(self, name):
        if name == "x":
            return 99
        return object.__getattribute__(self, name)
h = H()
s = 0
for _ in range(3):
    s += h.x
print(s, h.__dict__)
class Count:
    calls = 0
    def __getattribute__(self, name):
        type(self).calls += 1
        return object.__getattribute__(self, name)
    def m(self, a, b=2):
        return a + b
c = Count()
print(sum(c.m(i) for i in range(3)), Count.calls)
