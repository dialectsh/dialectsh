# SPDX-License-Identifier: MIT
class Keys(set):
    def __iter__(self):
        raise AssertionError

class Item:
    calls = 0
    def __hash__(self):
        self.calls += 1
        return 7

x = Item()
a, b = {x}, Keys([x])
print(a.issubset(b), a.issuperset(b), b.isdisjoint(b))
print(a.isdisjoint({1}), len(a.intersection(b)), x.calls)
