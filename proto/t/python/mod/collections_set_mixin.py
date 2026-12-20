# SPDX-License-Identifier: MIT
from collections.abc import MutableSet
class Bag(MutableSet):
    def __init__(self, it): self.s = set(it)
    def __iter__(self): return iter(self.s)
    def __len__(self): return len(self.s)
    def __contains__(self, x): return x in self.s
    def add(self, x): self.s.add(x)
    def discard(self, x): self.s.discard(x)
a = Bag([1, 2])
print(a & {2,3} == {2}, a.isdisjoint([4]))
a ^= {2, 3}
print(sorted(a))
a.clear()
print(len(a))
