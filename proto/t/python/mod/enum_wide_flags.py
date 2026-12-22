# SPDX-License-Identifier: MIT
from enum import IntFlag, auto
class Access(IntFlag):
    READ = 1
    WRITE = 1 << 84
    LIST = auto()
value = Access.READ | Access.WRITE
print(value, list(value), value in Access, Access.LIST.value)
print(Access._flag_mask_, Access._all_bits_, Access(value.value) is value)
from enum import verify, NAMED_FLAGS
print(verify(NAMED_FLAGS)(Access).__name__)
