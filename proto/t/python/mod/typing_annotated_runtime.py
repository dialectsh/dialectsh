# SPDX-License-Identifier: MIT
from typing import Annotated

class Label(Annotated[str, "title"]):
    pass

print(Label.__bases__, Label(42))

class Locked:
    def __setattr__(self, attr, value):
        raise RuntimeError(attr)

print(type(Annotated[Locked, "tag"]()) is Locked)
print(Annotated[int, "id"]("17"))
