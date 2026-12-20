# SPDX-License-Identifier: MIT
from enum import IntEnum
class Code(IntEnum):
    ready = 7
    def __str__(self): return self.name
print(format(Code.ready), format(Code.ready, "03d"))
