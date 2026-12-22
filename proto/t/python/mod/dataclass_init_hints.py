# SPDX-License-Identifier: MIT
from dataclasses import dataclass, field
from typing import get_type_hints
class Key:
    pass
@dataclass
class Entry:
    key: 'Key'
    size: int = field(init=False)
print(get_type_hints(Entry.__init__))
