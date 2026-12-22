# SPDX-License-Identifier: MIT
from typing import TypeAlias, Union, ClassVar

for item in TypeAlias, Union, ClassVar:
    try:
        print(issubclass(item, int))
    except TypeError as exc:
        print(type(exc).__name__)
