# SPDX-License-Identifier: MIT
from functools import singledispatch
from collections.abc import Mapping
@singledispatch
def label(x): return "other"
@label.register
def _(x: str | int): return "scalar"
@label.register(Mapping)
def _(x): return "mapping"
print(label(2), label('a'), label({}))
try:
    label.register(float | list[int], str)
except TypeError:
    print(label(1.0))
