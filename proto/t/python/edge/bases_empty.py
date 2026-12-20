# SPDX-License-Identifier: MIT
# assigning an empty tuple to __bases__ fails and keeps the class and its subclasses as they were
class A: pass
class B(A): pass
class C(B): pass
try:
    B.__bases__ = ()
except TypeError:
    print("TypeError")
print(B.__bases__ == (A,), [k.__name__ for k in C.__mro__])
