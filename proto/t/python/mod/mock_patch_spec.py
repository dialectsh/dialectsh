# SPDX-License-Identifier: MIT
from unittest.mock import patch

class Item:
    size = 1

class Box:
    item = Item

with patch.object(Box, "item", spec_set=True) as factory:
    item = factory()
    print(callable(factory), callable(item), isinstance(item, Item))
    try:
        item.extra = 1
    except AttributeError:
        print("strict")

with patch.object(Box, "item", spec=Item()) as value:
    print(callable(value))

with patch.object(Box, "item", spec=True, return_value=False):
    print(isinstance(Box.item(), Item))
