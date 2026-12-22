# SPDX-License-Identifier: MIT
from enum import Enum

class Record(Enum):
    A = ("x", False)
    B = (2, 0, None)

print(Record("x", False), Record(2, 0, None))
