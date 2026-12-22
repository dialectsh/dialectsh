# SPDX-License-Identifier: MIT
from decimal import Decimal
for value in [(0.0, (1,), 1), (0, (3, 10), 0), (0, '9', 1), (True, [0, 3], 2)]:
    try:
        print(Decimal(value))
    except ValueError as exc:
        print(type(exc).__name__)
