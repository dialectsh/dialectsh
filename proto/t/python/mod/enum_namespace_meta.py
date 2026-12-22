# SPDX-License-Identifier: MIT
from enum import Enum, EnumType
class Meta(EnumType):
    def __new__(meta, name, bases, ns):
        print(ns.member_names)
        return super().__new__(meta, name, bases, ns)
class Menu(Enum, metaclass=Meta):
    _ignore_ = 'cost'
    cost = 2
    TEA = cost
    class Details:
        pass
    try:
        TEA = 3
    except TypeError:
        pass
print(list(Menu), Menu.Details.__name__, hasattr(Menu, 'cost'))
