# SPDX-License-Identifier: MIT
import collections.abc
from typing import Callable, Concatenate, ParamSpec, TypeVar, TypeVarTuple

P = ParamSpec("P")
Q = ParamSpec("Q")
T = TypeVar("T")
Ts = TypeVarTuple("Ts")
for form in Callable, collections.abc.Callable:
    cb = form[Concatenate[int, P], T]
    print(cb[[str, float], bytes], cb[[], bool])
    print(cb[Concatenate[str, Q], T] == form[Concatenate[int, str, Q], T])
    print(form[P, int][Concatenate[str, Q]] == form[Concatenate[str, Q], int])
    print(form[[str, *Ts], T][int, float, bytes])
    for key in (int, (0, str), (int, str, float)):
        try:
            form[P, T][key]
        except TypeError as exc:
            print(str(exc).split()[0])
