# SPDX-License-Identifier: MIT
from abc import ABC, abstractmethod
class A(ABC):
    @abstractmethod
    def f(self): pass
try:
    A()
except TypeError:
    pass
else:
    assert False
class C(A):
    def f(self): return 2
assert C().f() == 2
A.register(str)
assert isinstance("a", A) and issubclass(str,A)
print("ok")
