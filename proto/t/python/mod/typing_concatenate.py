# SPDX-License-Identifier: MIT
from typing import Concatenate, ParamSpec

for args in ((), (int,), (int, ...), (str, ParamSpec("P"))):
    try:
        print(Concatenate[args])
    except TypeError as exc:
        print(exc)
