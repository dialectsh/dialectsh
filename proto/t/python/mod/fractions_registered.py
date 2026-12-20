# SPDX-License-Identifier: MIT
import numbers
from fractions import Fraction
@numbers.Rational.register
class Half:
    numerator = 1
    denominator = 2
    def __float__(self):
        return 0.5
    def __rmul__(self, value):
        return "custom"
x = Half()
f = Fraction(3, 4)
print(Fraction(x), x * f, f * x, x / f, x % f, Fraction(4) ** x)
