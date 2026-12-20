# SPDX-License-Identifier: MIT
"""Keyword-only, defaults, *args and **kw on the direct-call path."""
def f(a, b=2, *, c=3):
    return (a, b, c)
print(f(1), f(1, 5), f(1, c=9), f(b=4, a=0))
try:
    f(1, 2, 3)
except TypeError:
    print("TypeError positional")
try:
    f()
except TypeError:
    print("TypeError missing")
def g(*args, **kw):
    return args, sorted(kw.items())
def fwd(*args, **kw):
    return g(*args, **kw)
print(fwd(), fwd(1, 2), fwd(1, x=2))
def h(a, /, b, *rest, d, **kw):
    return a, b, rest, d, kw
print(h(1, 2, 3, 4, d=5, e=6))
def mut(x, acc=[]):
    acc.append(x)
    return acc
print(mut(1), mut(2))
f.__defaults__ = (20,)
print(f(1))
f.__kwdefaults__ = {"c": 30}
print(f(1))
def k(a, b):
    return a - b
k.__code__ = (lambda a, b: a + b).__code__
print(k(5, 3))
class M:
    def m(self, x, y=1):
        return x * y
    @staticmethod
    def s(x):
        return x + 1
    @classmethod
    def c(cls, x):
        return cls.__name__, x
o = M()
print(o.m(3), o.m(3, 4), M.m(o, 2), o.s(1), M.s(2), o.c(1), M.c(2))
bound = o.m
print([bound(i) for i in range(3)])
def ret_none(a, b):
    pass
print(ret_none(1, 2))
