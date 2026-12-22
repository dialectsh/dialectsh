# SPDX-License-Identifier: MIT
from enum import StrEnum, Flag
from collections import OrderedDict

Kind = StrEnum('Kind', 'MIXED Case')
print(Kind.MIXED.value, Kind.Case.value)
Bits = Flag('Bits', OrderedDict([('LEFT', 4), ('RIGHT', 8)]))
print(Bits.LEFT.value, Bits.RIGHT.value)
