# SPDX-License-Identifier: MIT
from dataclasses import dataclass

@dataclass
class Entry:
    key: int
    score: float

nan = float("nan")
e = Entry(1, nan)
print(e == e, e == Entry(1, nan))
