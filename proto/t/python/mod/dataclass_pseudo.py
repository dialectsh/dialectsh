# SPDX-License-Identifier: MIT
from dataclasses import dataclass, fields, InitVar, field
from typing import ClassVar
calls = []
@dataclass
class Entry:
    cache: ClassVar[dict] = {}
    value: InitVar[int]
    data: list = field(default_factory=lambda: calls.append(1) or [])
    def __post_init__(self, value):
        self.data.append(value)
try:
    Entry(0, extra=True)
except TypeError:
    print(calls)
print(Entry(4).data, [f.name for f in fields(Entry)])
