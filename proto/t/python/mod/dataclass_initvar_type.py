# SPDX-License-Identifier: MIT
from dataclasses import InitVar
for typ in (int, list[str], int | str):
    value = InitVar[typ]
    print(value.type == typ, repr(value))
