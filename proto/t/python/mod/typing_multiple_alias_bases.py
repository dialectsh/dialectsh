# SPDX-License-Identifier: MIT
from typing import Generic, TypeVar, List
T = TypeVar("T")
U = TypeVar("U")

class Left(Generic[T]): pass
class Right(Generic[U]): pass
class Pair(Left[T], Generic[U, T], Right[U]): pass
class Row(List[T], list): pass

print(Pair.__parameters__)
for cls in (Pair, Row):
    print([x.__name__ for x in cls.__bases__])
try:
    class Invalid(Left[T], Generic[U]): pass
except TypeError:
    print("undeclared")
