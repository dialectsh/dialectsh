# SPDX-License-Identifier: MIT
from typing import NamedTuple
import warnings

with warnings.catch_warnings(record=True) as seen:
    warnings.simplefilter("always")
    print(NamedTuple("Blank")()._fields)
    print(NamedTuple("Point", x=int, y=int)(2, 4))
    try:
        NamedTuple("Bad", [], more=str)
    except TypeError:
        print("mixed fields")
    print([w.category.__name__ for w in seen])
