# SPDX-License-Identifier: MIT
from contextvars import ContextVar, Context

class Name(str):
    pass

name = Name("color")
key = ContextVar(name)
a = Context()
a.run(key.set, 5)
print(key.name is name, a == a.copy(), a == Context())
try:
    hash(a)
except TypeError:
    print("unhashable")
