# SPDX-License-Identifier: MIT
from dataclasses import dataclass, KW_ONLY

@dataclass
class Entry:
    a: int
    b: str
    c: int
    _: KW_ONLY
    d: int

for args in ({}, {"a": 1}, {"z": 4}, {"a": 1, "b": "hi", "c": 2}):
    try:
        Entry(**args)
    except TypeError as exc:
        print(exc)
