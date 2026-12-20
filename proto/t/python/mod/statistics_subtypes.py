# SPDX-License-Identifier: MIT
import statistics
from decimal import Decimal
from fractions import Fraction
class Reading(float):
    pass
class Unit(Decimal):
    def __truediv__(self, value):
        return Unit(super().__truediv__(value))
for x in (Reading("inf"), Reading("nan")):
    y, d = statistics._exact_ratio(x)
    print(type(y).__name__, d)
z = statistics._convert(Fraction(3, 8), Unit)
print(type(z).__name__, z)
