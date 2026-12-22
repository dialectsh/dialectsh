# SPDX-License-Identifier: MIT
import dataclasses as d
from copy import deepcopy
@d.dataclass(frozen=True)
class Record:
    __slots__ = ('x',)
    x: int
p = Record(7)
try:
    deepcopy(p)
except d.FrozenInstanceError as exc:
    print(exc)
Record.__getstate__ = d._dataclass_getstate
Record.__setstate__ = d._dataclass_setstate
print(deepcopy(p))
