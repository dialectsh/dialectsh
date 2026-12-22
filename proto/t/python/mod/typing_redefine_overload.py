# SPDX-License-Identifier: MIT
from typing import overload, get_overloads, clear_overloads

def factory():
    @overload
    def parse(x: int): ...
    @overload
    def parse(x: str): ...
    def parse(x):
        return x
    return parse

for i in range(2):
    parse = factory()
    print([fn.__annotations__["x"] for fn in get_overloads(parse)])
clear_overloads()
print(get_overloads(parse))
