# SPDX-License-Identifier: MIT
from typing import TypeVar, ParamSpec, Union

for form in TypeVar, ParamSpec:
    for bound in ("Future", Union, (int, str), None):
        try:
            print(form("T", bound=bound).__bound__)
        except TypeError as exc:
            print(type(exc).__name__)
