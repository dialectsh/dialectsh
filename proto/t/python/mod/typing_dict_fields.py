# SPDX-License-Identifier: MIT
from typing import TypedDict, ReadOnly, Required, NotRequired, get_type_hints

Base = TypedDict("Base", {"name": ReadOnly[str], "id": Required[int]}, total=False)
class Row(Base):
    name: str
    tag: NotRequired[ReadOnly[str]]

for cls in (Base, Row):
    print(cls.__total__, sorted(cls.__required_keys__), sorted(cls.__optional_keys__))
    print(sorted(cls.__readonly_keys__), sorted(cls.__mutable_keys__), get_type_hints(cls))
print(Row(name='a', id=4))
