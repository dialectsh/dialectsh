# SPDX-License-Identifier: MIT
# Complete and incomplete frames, including ordered keyword fallback.
def combine(a, /, b=1, *, c=2):
    return a, b, c


print(combine(1, c=False, b=None))
print(combine(*(1,), c=3, b=4))
for call in (lambda: combine(1, a=2, c=3), lambda: combine(1, 2, b=3, c=4)):
    try:
        call()
    except TypeError:
        print("rejected")


def collect(**kw):
    return list(kw.items())


print(collect(z=1, y=2, x=3))
print(collect(z=1, **{"x": 2}, y=3))


class Key:
    def __hash__(self):
        return 7

    def __eq__(self, other):
        return NotImplemented


class Child(Key):
    def __eq__(self, other):
        return True

    __hash__ = Key.__hash__


class Slot:
    def __get__(self, obj, owner):
        print(owner.__name__)
        return lambda: 7


index = {Key(): "found"}
print(index[Child()])
Key.__hash__ = Slot()
Key.__eq__ = lambda self, other: True
print(index[Key()])


class Number(int):
    def __format__(self, spec):
        return "custom " + spec


for n in (0, -42, -(2**63), 2**63 - 1, 2**64, Number(1)):
    print(f"{n:06d} {n:022} {n:d} {n}")

import json
print(json.dumps(['plain', '"', '\\', '\x00', '\x1f', '\x7f', 'é']))
print(",".join(("a", "b")), ",".join(["c", "d"]))

for x in (-(2**63), -1, 0, 2**31, 2**63 - 1, -0.0, 1.5):
    for y in (-(2**63), -1, 0, 2**31, 2**63 - 1, -0.0, 1.5):
        a = b = c = x
        a += y
        b -= y
        c *= y
        print(a, b, c, x == y, x != y, x < y)
