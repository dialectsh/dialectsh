# SPDX-License-Identifier: MIT
from dataclasses import dataclass

@dataclass
class Entry:
    key: int
    score: float
    __match_args__ = ("score",)

print(Entry.__match_args__)
