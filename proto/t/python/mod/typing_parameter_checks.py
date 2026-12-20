# SPDX-License-Identifier: MIT
import pickle
from typing import TypeVar, ParamSpec
T = TypeVar("T")
P = ParamSpec("P")
print(pickle.loads(pickle.dumps(T)) is T)
print(P.__typing_subst__([None]) == (type(None),))
for make in (lambda: TypeVar("U", int), lambda: P.__typing_subst__(int)):
    try:
        make()
    except TypeError:
        print("invalid")
