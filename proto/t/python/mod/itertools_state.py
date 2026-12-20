# SPDX-License-Identifier: MIT
from itertools import count, repeat
import copy, pickle
import warnings
warnings.simplefilter("ignore", DeprecationWarning)
for it in count(3, 2), repeat("ok", 2), repeat(False):
    print(next(it), it, next(copy.copy(it)), next(pickle.loads(pickle.dumps(it))))
print(repeat(None, -2))
print(next(count(2j)))
try:
    count(step="x")
except TypeError:
    print("non-number")
