# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field
@dataclass
class Entry:
    key: int
    values: list = field(default_factory=list)
    def __setattr__(self, name, value):
        print(name)
        object.__setattr__(self, name, value)
print(Entry(4))
