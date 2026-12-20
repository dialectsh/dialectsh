# SPDX-License-Identifier: MIT
from enum import Enum, IntEnum, Flag, IntFlag, auto, unique
class C(Enum):
    A = auto()
    B = auto()
    ALSO = 1
assert C.A is C(1) is C["ALSO"] and [x.name for x in C] == ["A","B"]
assert C.B.value == 2 and str(C.A) == "C.A" and len(C.__members__) == 3
try:
    unique(C)
except ValueError:
    pass
else:
    assert False
@unique
class I(IntEnum):
    A = 3
assert I.A + 1 == 4 and str(I.A) == "3"
class F(Flag):
    A = auto()
    B = auto()
assert (F.A | F.B).name == "A|B" and ~F.A is F.B
class X(IntFlag):
    A = 1
    B = 2
assert X.A | X.B == 3 and X.A in X(3)
print("ok")
