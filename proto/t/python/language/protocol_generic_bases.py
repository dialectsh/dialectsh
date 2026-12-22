# SPDX-License-Identifier: MIT
from typing import Generic, Protocol, TypeVar, Union

T = TypeVar("T")
class Reader(Generic[T], Protocol):
    def read(self) -> T: ...

class Writer[T](Protocol, object):
    def write(self, data: T): ...

print(Reader.__bases__, Writer.__bases__)
try:
    isinstance(1, Reader[int])
except TypeError as exc:
    print(exc)
try:
    class Invalid(Union[int, str]):
        pass
except TypeError as exc:
    print(exc)
