# SPDX-License-Identifier: MIT
from enum import Flag, IntFlag, CONFORM

class Mask(Flag):
    FIRST = 1
    LAST = 8

class Bits(IntFlag):
    A = 1

class Level(Flag, boundary=CONFORM):
    LOW = 1
    HIGH = 8

print(Level(-2), Bits(-2), Bits(-4))
try:
    Mask(3)
except ValueError as exc:
    print(exc)
