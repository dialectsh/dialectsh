# SPDX-License-Identifier: MIT
import typing

for base in typing.ParamSpec, typing.TypeVar, typing.TypeVarTuple:
    for item in (base, base("T")):
        try:
            class Child(item):
                pass
        except TypeError as exc:
            print(exc)
P = typing.ParamSpec("P")
Ts = typing.TypeVarTuple("Ts")
for item in (P.args, P.kwargs, *Ts):
    try:
        class Child(item):
            pass
    except TypeError as exc:
        print(exc)
