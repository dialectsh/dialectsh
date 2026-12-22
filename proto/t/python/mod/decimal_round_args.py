# SPDX-License-Identifier: MIT
from decimal import Decimal
x = Decimal('1.23')
for fn, args in [(x.__round__, (1, 2)), (x.__ceil__, (0,)), (x.__floor__, (0,))]:
    try:
        fn(*args)
    except TypeError as exc:
        print(type(exc).__name__)
