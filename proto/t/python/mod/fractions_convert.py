# SPDX-License-Identifier: MIT
from fractions import Fraction as F
from decimal import Decimal

class Count(int):
    pass

print(F(Count(4), 6), F.from_float(0.1), F.from_decimal(Decimal("0.1")))
print(F(Decimal("1e-8")), F.from_decimal(7), F.from_float(5))
for v in [Decimal("NaN"), Decimal("-Infinity")]:
    try:
        print(v.as_integer_ratio())
    except (ValueError, OverflowError) as e:
        print(e)
