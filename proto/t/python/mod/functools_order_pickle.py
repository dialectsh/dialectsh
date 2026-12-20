# SPDX-License-Identifier: MIT
import functools
import pickle

@functools.total_ordering
class Rank:
    def __gt__(self, other):
        return False

for method in (Rank.__le__, Rank.__lt__, Rank.__ge__):
    print(all(pickle.loads(pickle.dumps(method, p)) is method for p in (0, 2, 5)))
