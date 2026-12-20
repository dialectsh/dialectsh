# SPDX-License-Identifier: MIT
from typing import Generic, Protocol, TypeVar, TypeVarTuple, Unpack

T = TypeVar('T')
Ts = TypeVarTuple('Ts')
for base in (Generic, Protocol):
    for arg in ((), int, Ts, (T, T), (Unpack[Ts], Unpack[Ts]), (T, Unpack[Ts])):
        try:
            print(len(base[arg].__parameters__))
        except TypeError:
            print("invalid")
try:
    Generic["T+"]
except SyntaxError:
    print("syntax")
