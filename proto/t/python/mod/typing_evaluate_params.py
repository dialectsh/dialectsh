# SPDX-License-Identifier: MIT
import typing
import warnings
import pickle

ref = typing.ForwardRef("list[X]")
param = typing.TypeVar("X")
print(ref._evaluate({}, {}, (param,), recursive_guard=frozenset()))
with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(typing._eval_type(list["str"], {}, {}))
    print(seen[0].category.__name__)
try:
    pickle.dumps(ref)
except TypeError:
    print("compiled code")
