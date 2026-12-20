# SPDX-License-Identifier: MIT
from inspect import signature
from itertools import accumulate
import operator
for f in (len, print, sorted, list, list.append, [].append, [].sort, str.split,
          int.to_bytes, dict.get, operator.add, accumulate, object.__new__):
    print(f.__text_signature__, signature(f))
print(signature(dict.__init__), dict.update.__text_signature__)
for f in (max, dict.pop, int):
    print(f.__text_signature__)
    try:
        signature(f)
    except ValueError:
        print("unavailable")
