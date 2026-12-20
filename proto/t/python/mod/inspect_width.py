# SPDX-License-Identifier: MIT
import inspect
from typing import List, Optional

def save(x: List[str], /, *, key: Optional[int] = None) -> bool:
    pass

s = inspect.signature(save)
print(s.format())
print(s.format(max_width=10))
print(inspect.formatannotation(List[int]))
