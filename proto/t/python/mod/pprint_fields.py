# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field
from types import SimpleNamespace
from pprint import pformat
@dataclass
class Entry:
    a: object
    b: str
    c: int = field(default=3, repr=False)
item = Entry(None, 'two')
item.a = item
print(pformat(item, width=8))
print(pformat(SimpleNamespace(z=3, a=1), width=10))
