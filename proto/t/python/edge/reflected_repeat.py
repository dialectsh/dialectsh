# SPDX-License-Identifier: MIT
class N(int):
    def __rmul__(self, other): return "wow"

class L(list): pass
class Custom(list):
    def __mul__(self, other): return "custom"

n = N(3)
print([1] * n, "q" * n, L([1]) * n, Custom() * n)
print(list.__mul__([1], n), L([1]) * 2)
