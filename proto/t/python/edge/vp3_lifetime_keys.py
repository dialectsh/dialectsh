# SPDX-License-Identifier: MIT
import gc
import weakref
from functools import cmp_to_key


class Token:
    def __del__(self):
        print("released", factory.obj)


factory = cmp_to_key(mycmp=lambda a, b: a - b)
other = cmp_to_key(lambda a, b: b - a)
print(factory.obj, factory(obj=2) < other(3), factory(1)(3).obj)
factory.obj = False
print(factory.obj, factory < factory(2))
factory.obj = Token()
factory.obj = 8
factory.obj = Token()
del factory.obj
print(factory.obj)
try:
    factory == factory
except AttributeError:
    print("uninitialized")
try:
    factory(2) == 1
except TypeError:
    print("wrong type")


class Linked:
    pass


owner = Linked()
ref = weakref.ref(owner)
owner.link = factory(owner)
print(any(obj is owner for obj in gc.get_objects()))
del owner
gc.collect()
print(ref())

for value in (-2, -1, 3, 1 << 80, 1.5, None):
    for query in (gc.get_objects, gc.collect):
        try:
            print(type(query(generation=value)))
        except Exception as exc:
            print(type(exc))
