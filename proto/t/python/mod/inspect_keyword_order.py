# SPDX-License-Identifier: MIT
from inspect import signature
a = signature(lambda *, one, two=2: None)
b = signature(lambda *, two=2, one: None)
print(a == b, hash(a) == hash(b), a, b)
