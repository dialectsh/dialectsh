# SPDX-License-Identifier: MIT
from enum import StrEnum, auto
class Shade(StrEnum):
    BLUE = auto()
print(str(Shade.BLUE), Shade.BLUE == 'blue')
