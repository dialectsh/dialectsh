# SPDX-License-Identifier: MIT
from typing import Annotated, Callable, List, Union
from collections.abc import Iterable

class IndexOnly:
    __iter__ = None
    def __getitem__(self, i):
        raise IndexError

for form in (List, Union, Callable[..., str], Annotated[int, 1], IndexOnly()):
    try:
        iter(form)
    except TypeError as exc:
        print(isinstance(form, Iterable), 'object is not iterable' in str(exc))
print(len(list(list[int])))
