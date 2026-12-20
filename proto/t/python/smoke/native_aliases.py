# SPDX-License-Identifier: MIT
import inspect
from collections import ChainMap, deque, defaultdict
from weakref import WeakKeyDictionary

for cls, names in ((deque, ("copy", "__copy__")), (defaultdict, ("__copy__", "copy"))):
    obj = cls()
    for name in names:
        method = getattr(cls, name)
        bound = getattr(obj, name)
        assert method is getattr(cls, name)
        print(method.__name__, inspect.signature(method), bound.__name__, inspect.signature(bound))

for cls in (ChainMap, WeakKeyDictionary):
    for name in {"copy", "__copy__"}:
        print(inspect.signature(getattr(cls, name)), inspect.signature(getattr(cls(), name)))
