# SPDX-License-Identifier: MIT
from typing import TypeVar, TypeVarTuple, Generic, Protocol

A = TypeVar("A", default=str)
B = TypeVar("B")
Ts = TypeVarTuple("Ts")
for form in Generic, Protocol:
    for args in ((A, B), (*Ts, A), (B, A)):
        try:
            print(form[args])
        except TypeError as exc:
            print(type(exc).__name__)
