# SPDX-License-Identifier: MIT
class Parent:
    value = False

    def pack(self, a, b, c, d):
        return a, b, c, d


class Child(Parent):
    pass


obj = Child()
print(Child.value, obj.value, obj.pack(1, False, None, 4))
obj.value = 2
Parent.value = 3
print(Child.value, obj.value)
Parent.value = property(lambda self: 4)
print(obj.value)
Parent.__getattribute__ = lambda self, key: 5
print(obj.value)
del Parent.__getattribute__
del Parent.value
Parent.__getattr__ = lambda self, key: 6
print(obj.value, obj.missing)


class Slotted:
    __slots__ = ("value",)


slot = Slotted()
slot.value = False
print(slot.value)


def collect(a, b, c, d, **kw):
    return a, b, c, d, kw


print(collect(0, 1, 2, 3))
print(collect(0, 1, d=3, **{"c": 2}, extra=4))
try:
    collect(0, 1, d=3, **{"d": 2})
except TypeError:
    print("duplicate")

for i in range(3):
    for j in range(i):
        break
    else:
        continue
    print(i)
