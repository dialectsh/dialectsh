# SPDX-License-Identifier: MIT
from typing import Final, ClassVar, Never, Annotated
for f in (lambda: Final(), lambda: ClassVar[int, str], lambda: isinstance(2, Never), lambda: Annotated[int]):
    try:
        f()
    except TypeError:
        print("invalid")
