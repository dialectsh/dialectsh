# SPDX-License-Identifier: MIT
from typing import Protocol, runtime_checkable, get_protocol_members, ContextManager

class Resource(ContextManager, Protocol):
    name: str

Resource.extra = 1
print(Resource._is_protocol, sorted(get_protocol_members(Resource)))
try:
    class Invalid(dict, Protocol):
        pass
except TypeError:
    print("nominal base rejected")

@runtime_checkable
class HasRead(Protocol):
    def read(self): ...

class Stream(Protocol):
    read: object

print(issubclass(Stream, HasRead))

@runtime_checkable
class HasLabel(Protocol):
    label: str

    @classmethod
    def __subclasshook__(cls, other):
        return hasattr(other, "label")

class Record:
    label = "row"

print(issubclass(Record, HasLabel))
