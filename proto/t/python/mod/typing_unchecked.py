# SPDX-License-Identifier: MIT
from typing import get_type_hints, no_type_check

class Separate:
    n: int

@no_type_check
class Container:
    other = Separate
    class Item:
        x: 'unknown'
    @staticmethod
    def load(x: 'unknown'): pass

for obj in (Container.Item, Container.load, Separate):
    print(get_type_hints(obj))
