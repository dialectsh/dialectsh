# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field
from inspect import signature
@dataclass
class Entry:
    key: str
    valid: bool = False
    data: list = field(default_factory=list, kw_only=True)
print(Entry.__doc__)
print(signature(Entry), signature(Entry.__init__))
