# SPDX-License-Identifier: MIT
def combine(a, b, /, c, d):
    return a, b, c, d


def other(a, b, d, c):
    return a, b, d, c


print(combine(False, 2, d=None, c=3))
print(combine(1, 2, 3, d=False))
try:
    combine(a=1, b=2, c=3, d=4)
except TypeError:
    print("positional only")
combine.__code__ = other.__code__
print(combine(d=4, c=3, a=1, b=2))
try:
    combine(1, 2, b=3, d=4)
except TypeError:
    print("duplicate")


def collect(*args, **kw):
    print(args, list(kw.items()))


collect(False, None, z=1, a=2)
print((lambda x: x)(x=False))
print((lambda x, y: x - y)(y=1, x=3))
print((lambda x, y, z: (x, y, z))(1, z=3, y=2))
