# SPDX-License-Identifier: MIT
from typing import Callable, Union

class Fixed[T]:
    def __setattr__(self, name, value):
        raise RuntimeError("read-only")

print(isinstance(Fixed[int](), Fixed))
print(Callable[[None], int].__args__)
print(Union[int | float], Union[int | float].__origin__ is Union)
print(Union[None, int, str])
