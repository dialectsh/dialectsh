# SPDX-License-Identifier: MIT
from collections.abc import MutableSequence
class Items(MutableSequence):
    def __init__(self):
        self.items = []
    def __len__(self):
        return len(self.items)
    def __getitem__(self, i):
        return self.items[i]
    def __setitem__(self, i, v):
        self.items[i] = v
    def __delitem__(self, i):
        del self.items[i]
    def insert(self, i, v):
        self.items.insert(i, v)
x = Items()
x.extend(range(5))
x.reverse()
print(x.pop(), x.index(3), list(x))
class Missing(MutableSequence):
    pass
try:
    Missing()
except TypeError:
    print("abstract")
