# SPDX-License-Identifier: MIT
import enum
class Base(enum.Enum):
    @enum.property
    def key(self):
        return self.value + 10
class Item(Base):
    key = 1
    other = 2
print(Item.key is Item(1), Item.key.key, Item.other.key, "key" in dir(Item.other))
