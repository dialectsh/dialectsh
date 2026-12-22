# SPDX-License-Identifier: MIT
from collections import UserDict, UserString
from inspect import signature

d = UserDict(x=False)
print(list(signature(d.pop).parameters))
print(d.pop(key="x"), d.pop(key="x", default=0))
print(UserString.maketrans("a", "z"))
