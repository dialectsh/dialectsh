# SPDX-License-Identifier: MIT
from typing import Annotated, ClassVar, Final, Generic, List, Optional, Protocol, TypeVar, Union

T = TypeVar("T")
for arg in (Generic[T], Protocol, Union, Final[int], ClassVar[int]):
    for apply in (T.__typing_subst__, List.__getitem__, Optional.__getitem__):
        try:
            apply(arg)
        except TypeError:
            print("invalid")
print(Annotated[ClassVar[Final[int]], "tag"])
