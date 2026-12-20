# SPDX-License-Identifier: MIT
from typing import TypeVar, TypeVarTuple, Tuple
X = TypeVar("X")
Y = TypeVar("Y")
Ts = TypeVarTuple("Ts")
print(dict[X, Y][*Tuple[int, str]] == dict[int, str])
print(tuple[X, *Ts, Y][*tuple[int, ...]] == tuple[int, *tuple[int, ...], int])
try:
    list[X][*Ts]
except TypeError:
    print("fixed")
