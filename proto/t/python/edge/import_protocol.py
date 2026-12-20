# SPDX-License-Identifier: MIT
import builtins
import builtins as same
from builtins import len as size, range as series
print(builtins is same, type(builtins).__name__, size(series(4)))
keep = builtins.len
try:
    builtins.len = lambda seq: 11
    print(len([1]), size([1]), builtins.len([1]))
finally:
    builtins.len = keep
print(len([1]))

def lookup():
    from builtins import (sum, range as items,)
    return sum(items(4))

print(lookup())
try:
    import dshpy_nonexistent
except ModuleNotFoundError as e:
    print(e.name, e.path, isinstance(e, ImportError))
try:
    from builtins import does_not_exist
except ImportError as e:
    print(e.name)

class Fake:
    answer = 42

def provider(name, global_ns, local_ns, requested, level):
    print(name, global_ns is local_ns, requested, level)
    return Fake

d = {"__builtins__": {"__import__": provider}}
exec("import another\nfrom another import answer", d)
print(d["another"] is Fake, d["answer"])
