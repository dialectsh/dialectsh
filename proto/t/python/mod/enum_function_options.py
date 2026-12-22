# SPDX-License-Identifier: MIT
from enum import Enum
Color = Enum("Color", names="RED BLUE", type=None, qualname="Palette.Color")
print(Color.__qualname__, list(Color))
