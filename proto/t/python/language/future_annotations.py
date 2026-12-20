# SPDX-License-Identifier: MIT
"""Postponed annotations keep names symbolic and preserve normal evaluation."""

from __future__ import (annotations as feature,)
from __future__ import annotations

events = []


def mark(value):
    events.append(value)
    return value


def inspect(fn):
    print("decorate", fn.__annotations__)
    return fn


@inspect
def build(
    a: mark('pos') = mark(1), /, b: list[Missing | None] = mark(2),
    *tail: *Ts, flag: "text" = mark(3), **options: dict[str, int],
) -> tuple[Missing, ...]:
    return a, b, tail, flag, options


class Record:
    __value: __Private
    other: "Record" = mark("class")

    def get(self, __name: __Private) -> Record | None:
        return self


def outer():
    local_type = object()
    item: local_type

    def inner(x: local_type) -> type(local_type):
        return x

    return inner


left, right = outer(), outer()
print(left.__annotations__, left.__code__.co_freevars, outer.__code__.co_cellvars)
print(left.__annotations__ is right.__annotations__, build(extra=True))
print(Record.__annotations__, Record.get.__annotations__)
print(Record().get.__annotations__ is Record.get.__annotations__)
point: tuple[float, float] = mark((1, 2))
unbound: Missing
(parenthesized): mark('skip')
record = Record()
record.value: mark('skip') = mark(4)
values = {}
values[mark("key")]: mark('skip')
print(events, record.value, values)
print(__annotations__, 'unbound' in globals())
print(annotations is feature, feature.compiler_flag, feature.getOptionalRelease(), feature.getMandatoryRelease())
print(feature, __doc__)

# A reference used only in postponed annotations creates no scope conflict.
global Missing
