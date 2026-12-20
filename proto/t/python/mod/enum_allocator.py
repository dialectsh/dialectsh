# SPDX-License-Identifier: MIT
from enum import Enum
class Tagged(Enum):
    def __new__(cls, code, label):
        obj = object.__new__(cls)
        obj._value_ = code
        obj.label = label
        return obj
class Kind(Tagged):
    a = 1, "first"
    b = 1, "other"
print("label" in dir(Kind.a))
print(Kind.a.label, Kind(1) is Kind.b, Kind.__new__(Kind, 1) is Kind.a)
try:
    class Bad(Enum):
        def __new__(cls, value):
            return super().__new__(cls, value)
        a = 1
except TypeError:
    print("invalid allocator")
