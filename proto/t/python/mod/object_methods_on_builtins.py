# SPDX-License-Identifier: MIT
# Every name dir() lists for a built-in value can be read, and object's methods work on built-in values.
import sys
for value in ("s", {}, [], 1, 1.5, (), b"", set(), True, len, sys, object()):
    print(type(value).__name__, [name for name in dir(value) if not hasattr(value, name)])
print((5).__str__(), [1].__str__(), {1: 2}.__format__(""), "ab".__getattribute__("upper")(), (1.5).__format__(".1f"))
print({}.__lt__({}), (1).__init_subclass__(), "s".__getstate__(), [1].__dir__() == dir([1]) or sorted([1].__dir__()) == dir([1]))
for value in (5, "s", (1,), b"x"):
    print(value.__reduce_ex__(2)[1])
print(list([1, 2].__reduce_ex__(2)[3]), list({1: 2}.__reduce_ex__(2)[4]), {1}.__reduce_ex__(2))
try:
    "s".__setattr__("x", 1)
except AttributeError:
    print("read-only")
print(int | str, type.__or__(int, str), type.__or__(int, 3), int | None, int | list[int])
