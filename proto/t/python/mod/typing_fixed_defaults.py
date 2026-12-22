# SPDX-License-Identifier: MIT
from typing import TypeVar, Generic, List

T = TypeVar("T")
U = TypeVar("U")
V = TypeVar("V", default=int)
class Bundle(Generic[T, U, V]):
    pass
class Shape:
    __parameters__ = (T,)

print(List[Shape()].__parameters__)
print(Bundle[str, bytes].__args__)
print(Bundle[T, *tuple[int, ...]][str].__args__)
try:
    Bundle[int]
except TypeError as exc:
    print(str(exc).split(";")[-1])
from typing import TypeVarTuple
Ts = TypeVarTuple("Ts")
try:
    tuple[Ts][int, str]
except TypeError:
    print("bare pack")
