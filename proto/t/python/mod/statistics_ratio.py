# SPDX-License-Identifier: MIT
import statistics as s
from decimal import Decimal
from fractions import Fraction
print(s.mean([Decimal("1.2"), Decimal("2.3")]))
print(s.mean([1e100, 1, -1e100]))
print(s._sum([Fraction(1, 3), 2]), s._exact_ratio(float("inf")))
print(s._coerce(int, float), s._convert(Fraction(3, 2), int))
