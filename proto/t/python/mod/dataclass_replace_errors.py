# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field, InitVar, replace

@dataclass
class Entry:
    key: str
    salt: InitVar[int]
    active: bool = field(init=False, default=True)

e = Entry("abc", 1)
for changes in ({}, {"salt": 2, "active": False}):
    try:
        replace(e, **changes)
    except Exception as exc:
        print(type(exc).__name__, exc)
