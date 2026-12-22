# SPDX-License-Identifier: MIT
from typing import Generic, Tuple, TypeVarTuple, Unpack

Ts = TypeVarTuple("Ts", default=Unpack[Tuple[str, float]])
class Group(Generic[*Ts]):
    pass

print(Group[()].__args__)
part = Group[bytes, *Ts]
for args in (Unpack[tuple[int, str]], Unpack[list[int]], Unpack[Tuple[int]]):
    try:
        print(part[args].__args__)
    except TypeError as exc:
        print(exc)
