# SPDX-License-Identifier: MIT
from fractions import Fraction as F
from numbers import Rational
x = F(6,-8)
print(x, repr(x), x.numerator, x.denominator, isinstance(x,Rational))
print(float(x), int(x), abs(x), -x, x**2)
print(x + F("1/2"), 2*x, F("0.125") / x, 1-x, x<0, x==F(-0.75))
print(F(3.141592653589793).limit_denominator(1000), F(-1, 2).limit_denominator(1))
print({F(1,2): "half"}[0.5], hash(F(-2,3)) == hash(F(-4,6)))
