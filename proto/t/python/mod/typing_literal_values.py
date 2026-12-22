# SPDX-License-Identifier: MIT
from typing import Literal

a = Literal[False, Literal[0, 'blue', False], 0]
b = Literal['blue', 0, False]
print(a.__args__, a == b, hash(a) == hash(b))
print(Literal[False] == Literal[0], Literal[[], []].__args__)
