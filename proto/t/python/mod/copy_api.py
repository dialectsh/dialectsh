# SPDX-License-Identifier: MIT
from copy import copy, deepcopy
a = []
a.append(a)
b = deepcopy(a)
assert b is b[0] and b is not a and copy(a)[0] is a
class C:
    def __copy__(self): return 3
    def __deepcopy__(self, memo): return 4
c = C()
memo = {}
assert copy(c) == 3 and deepcopy(c, memo) == memo[id(c)] == 4
print("ok")
