# SPDX-License-Identifier: MIT
from functools import singledispatch

@singledispatch
def render(x):
    return "default"

def invalid(x: int | list[int]):
    return "unexpected"

for value in (invalid, 3):
    try:
        render.register(value)
    except TypeError as exc:
        print(exc)
print(render(1))
