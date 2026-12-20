# SPDX-License-Identifier: MIT
from copy import copy, deepcopy
from weakref import WeakValueDictionary, WeakKeyDictionary
class Item:
    pass
k, v = Item(), Item()
for factory in (WeakValueDictionary, WeakKeyDictionary):
    d = factory({k: v})
    print(copy(d)[k] is v)
    other = deepcopy(d)
    key, value = next(iter(other.items()))
    print(key is k, value is v)
