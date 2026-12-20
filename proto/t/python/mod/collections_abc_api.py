# SPDX-License-Identifier: MIT
from collections import abc, deque
assert isinstance({},abc.Mapping) and issubclass(list,abc.Sequence)
assert isinstance(deque(),abc.Iterable) and isinstance("hi",abc.Collection)
assert isinstance(iter([]),abc.Iterator)
assert not isinstance([],abc.Hashable)
class D: pass
abc.MutableMapping.register(D)
assert isinstance(D(),abc.Mapping) and issubclass(D,abc.Collection)
assert isinstance(print,abc.Callable) and isinstance({}.keys(),abc.Set)
assert isinstance(None,abc.Hashable) and not isinstance(deque(),abc.Hashable)
print("ok")
