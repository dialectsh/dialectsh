# SPDX-License-Identifier: MIT
from dataclasses import KW_ONLY, dataclass, field, fields
from typing import ClassVar

@dataclass
class Entry:
    key: str
    _: KW_ONLY
    count: int = field(default=1)
    value: int = field(kw_only=False)

print(Entry('x', 2), Entry.__match_args__)
print([(f.name, f.kw_only) for f in fields(Entry)])
for annotations in ({}, {'x': ClassVar[int]}, {'x': int, 'a': KW_ONLY, 'b': KW_ONLY}):
    try:
        dataclass(type('Bad', (), {'x': field(kw_only=True), '__annotations__': annotations}))
    except TypeError as e:
        print(e)
