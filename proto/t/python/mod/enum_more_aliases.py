# SPDX-License-Identifier: MIT
from enum import Enum

class Kind(Enum):
    A = 10
    B = 20

Kind.A._add_alias_("FIRST")
Kind.B._add_value_alias_(22)
print(Kind.FIRST, Kind["FIRST"], Kind(22), list(Kind))
for add, item in [(Kind.B._add_alias_, "FIRST"), (Kind.A._add_value_alias_, 22)]:
    try:
        add(item)
    except (NameError, ValueError) as exc:
        print(type(exc).__name__)
