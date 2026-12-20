# SPDX-License-Identifier: MIT
from functools import partialmethod, singledispatchmethod
class Scale:
    def mul(self, factor, n):
        return n * factor
    double = partialmethod(mul, 2)
    @singledispatchmethod
    def describe(self, x):
        return "other"
    @describe.register(int)
    def integer(self, x):
        return self.double(x)
s = Scale()
print(s.double(3), Scale.double(s, 4), s.describe(5), s.describe("x"))
from functools import cached_property
try:
    cached_property(str).__get__(1)
except TypeError:
    print("unbound")
from functools import partial
class Add(partial):
    pass
print(Add(int.__add__, 3)(4))
