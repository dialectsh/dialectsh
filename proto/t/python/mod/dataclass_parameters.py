# SPDX-License-Identifier: MIT
import dataclasses, inspect
@dataclasses.dataclass(slots=True, frozen=True, kw_only=True)
class Item:
    name: str
print(Item.__dataclass_params__)
print(inspect.signature(dataclasses.dataclass))
