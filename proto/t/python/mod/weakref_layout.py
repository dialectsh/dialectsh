# SPDX-License-Identifier: MIT
import weakref

class Base:
    __slots__ = ()

class Child(Base):
    __slots__ = ("__weakref__",)

try:
    weakref.ref(Base())
except TypeError:
    print("no slot")
c = Child()
print(c.__weakref__)
r = weakref.ref(c)
print(c.__weakref__ is r, weakref.ref(c) is r)
