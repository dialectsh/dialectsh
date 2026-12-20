# SPDX-License-Identifier: MIT
from typing import Callable, ParamSpec, get_type_hints

P = ParamSpec("P")
class Callbacks:
    one: Callable["P", int]
    two: Callable[["P"], int]

for hint in get_type_hints(Callbacks).values():
    print(hint == Callable[P, int])
