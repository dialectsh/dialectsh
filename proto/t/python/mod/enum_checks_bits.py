# SPDX-License-Identifier: MIT
from enum import Flag, verify, NAMED_FLAGS, CONTINUOUS, show_flag_values
@verify(NAMED_FLAGS)
class Mask(Flag):
    ONE = 1
    FOUR = 4
    ALL = -1
print(show_flag_values(5 | (1 << 75)))
try:
    verify(CONTINUOUS)(Mask)
except ValueError as exc:
    print(exc)
