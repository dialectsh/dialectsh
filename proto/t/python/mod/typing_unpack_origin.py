# SPDX-License-Identifier: MIT
import typing as t
import re

P = t.ParamSpec("P")
Ts = t.TypeVarTuple("Ts")
item = (*Ts,)[0]
print(t.get_origin(t.Generic) is t.Generic, t.get_origin(P.args) is P)
print(t.get_origin(item) is t.Unpack, t.get_args(item) == (Ts,))
print(t.get_origin(t.Pattern) is re.Pattern, isinstance(re.compile("x"), t.Pattern))
print(issubclass(t.Tuple, t.Tuple), issubclass(t.Callable, t.Callable))
try:
    class Derived(t.Match):
        pass
except TypeError as e:
    print(e)
