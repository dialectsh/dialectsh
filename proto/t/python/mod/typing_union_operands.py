# SPDX-License-Identifier: MIT
from typing import TypeVar, ForwardRef, NewType, Union, get_args

for t in (TypeVar("T"), ForwardRef("T"), NewType("Id", int)):
    print(get_args(t | "X") == (t, ForwardRef("X")))
    print(get_args("X" | t) == (ForwardRef("X"), t))

def convert(x):
    return int(x)

print(Union[convert, str])
try:
    int | "X"
except TypeError:
    print("invalid")
