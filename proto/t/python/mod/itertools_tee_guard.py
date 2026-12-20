# SPDX-License-Identifier: MIT
from itertools import tee
class Source:
    first = True
    def __iter__(self): return self
    def __next__(self):
        if self.first:
            self.first = False
            return next(right)
        return 42
left, right = tee(Source())
try:
    next(left)
except RuntimeError:
    print(next(left), next(right))
print(tee((), False))
