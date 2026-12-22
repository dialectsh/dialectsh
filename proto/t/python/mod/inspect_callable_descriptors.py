# SPDX-License-Identifier: MIT
from functools import partialmethod
from inspect import signature

class Joiner:
    __call__ = ":".join

class Pair:
    def setup(self, first, second):
        self.items = first, second

    __init__ = partialmethod(setup, 1)

print(signature(Joiner()), signature(Pair))
print(Joiner()(["a", "b"]), Pair(2).items)
