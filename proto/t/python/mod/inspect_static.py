# SPDX-License-Identifier: MIT
import inspect
class A:
    x = 1
    @property
    def p(self): raise RuntimeError
    def m(self): pass
    def __getattr__(self, n): return "dyn"
a = A(); a.y = 2; a.x = 3
print(inspect.getattr_static(a, "x"), inspect.getattr_static(a, "y"), type(inspect.getattr_static(a, "p")).__name__)
print(type(inspect.getattr_static(A, "m")).__name__, inspect.getattr_static(a, "zz", "def"))
print(inspect.getattr_static(int, "__add__") is int.__dict__["__add__"])
try: inspect.getattr_static(a, "zz")
except AttributeError as e: print("AE", e)
