# SPDX-License-Identifier: MIT
from dataclasses import dataclass
class Warehouse:
    @dataclass(order=True)
    class Row:
        code: int
print(Warehouse.Row.__init__.__qualname__, Warehouse.Row.__lt__.__qualname__)
