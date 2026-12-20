# SPDX-License-Identifier: MIT
from enum import Flag, IntFlag
class Options(Flag):
    first = 1
    third = 4
class Open(IntFlag):
    first = 1
for cls in Options, Open:
    print([x in cls for x in (0, 5, 6, -1, "other")])
