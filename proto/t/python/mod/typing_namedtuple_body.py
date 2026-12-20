# SPDX-License-Identifier: MIT
from typing import NamedTuple


class Tag:
    def __set_name__(self, owner, name):
        self.label = owner.__name__ + "." + name


class Row(NamedTuple):
    key: Tag = Tag()
    info = Tag()


print(Row().key.label, Row.info.label, Row.__orig_bases__ == (NamedTuple,))
try:
    class Invalid(NamedTuple):
        a: int = 0
        b: str
except TypeError:
    print("default order")
try:
    class Conflict(NamedTuple):
        _fields = ()
except AttributeError:
    print("reserved")
