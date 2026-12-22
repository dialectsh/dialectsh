# SPDX-License-Identifier: MIT
from collections import namedtuple
from typing import NamedTuple
import pickle

Row = namedtuple("Row", ["code"])

class Table:
    class Cell[T](NamedTuple):
        value: T

print(Row.__module__, Table.Cell.__qualname__)
print([cls.__name__ for cls in Table.Cell.__bases__])
for obj in (Row("ok"), Table.Cell[int](3)):
    print(obj.__getnewargs__(), pickle.loads(pickle.dumps(obj)))
