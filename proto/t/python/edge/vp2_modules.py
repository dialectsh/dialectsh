# SPDX-License-Identifier: MIT
from collections import defaultdict, OrderedDict, namedtuple
from _collections import _tuplegetter
from functools import lru_cache, partial
from _functools import _lru_cache_wrapper
import pickle

Record = namedtuple("Record", ["value"])
field = Record.value
assert type(field) is _tuplegetter
field.__doc__ = "primary"
print(field, Record(42).value, pickle.loads(pickle.dumps(field)).__get__((False,)))
for index in [-1, 1]:
    try:
        _tuplegetter(index, None).__get__((True,))
    except IndexError:
        print("out of range")

d = OrderedDict()
view = d.items()
d["recursive"] = view
print(view)


class Child(defaultdict):
    pass


c = Child(int, {"a": 1})
for merged in (c | {"a": 4}, {"b": 2} | c):
    print(type(merged).__name__, merged.default_factory is int, list(merged.items()))

assert type(lru_cache()(int)) is _lru_cache_wrapper
wrapped = _lru_cache_wrapper(str, 2, False, lambda *args: args)
assert vars(wrapped) == {}
for number in [1, 1, 2, 3, 1]:
    print(wrapped(number), wrapped.cache_info())
wrapped.cache_clear()
print(wrapped.cache_info())
p = partial(int)
p.item = 1
del p.item
try:
    del p.__dict__
except TypeError as exc:
    print(str(exc))
