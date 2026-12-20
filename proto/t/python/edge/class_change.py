# SPDX-License-Identifier: MIT
class A:
    __slots__ = ["x", "y", "__dict__"]

class B:
    __slots__ = ["__dict__", "y", "x"]

class C:
    __slots__ = ["x", "z", "__dict__"]

a = A()
a.x, a.y, a.note = 4, False, "preserved"
a.__class__ = B
print(type(a).__name__, a.x, a.y, a.note)
for cls in (C, object, None):
    try:
        a.__class__ = cls
    except TypeError:
        print("rejected", type(a).__name__, a.x)

class ListA(list):
    pass

class ListB(list):
    pass

seq = ListA([1, 2])
seq.__class__ = ListB
print(type(seq).__name__, seq)

class Text(str):
    pass

del seq.__dict__
print(hasattr(seq, Text("attr")))
setattr(seq, Text("attr"), False)
print(getattr(seq, Text("attr")))
delattr(seq, Text("attr"))
print(vars(seq))
