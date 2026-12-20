# SPDX-License-Identifier: MIT
from collections import Counter, ChainMap, UserList
from copy import copy
from pickle import dumps, loads
class Missing(ChainMap):
    def __missing__(self, k):
        return "missing"
m = Missing({"a": 1}, {"b": 2})
n = m | {"a": 4}
print(n["a"], m["a"], n["c"], m.maps[1] is n.maps[1])
x = UserList([2])
x.attr = []
print(copy(x).attr is x.attr, copy(x).data is x.data)
print(loads(dumps(Counter("foo")))["o"])
