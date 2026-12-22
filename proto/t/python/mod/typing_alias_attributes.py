# SPDX-License-Identifier: MIT
from typing import Annotated, Generic, TypeVar
T = TypeVar('T')
class Item(Generic[T]):
    price = 3
A = Annotated[Item[str], 'retail']
print(A.price)
A.price = 4
print(Item.price, Item[float].price)
