# SPDX-License-Identifier: MIT
from enum import Enum, ReprEnum, IntEnum
class Code(int, Enum):
    ok = 2
class Score(float, ReprEnum):
    high = 2.5
class Number(IntEnum):
    five = 5
print(repr(Code.ok), str(Code.ok), format(Code.ok, ">9"))
print(str(Score.high), repr(Score.high), format(Score.high, ".2f"))
print(format(Number.five, "04d"))
