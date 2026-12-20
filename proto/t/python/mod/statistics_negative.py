# SPDX-License-Identifier: MIT
from statistics import _fail_neg, StatisticsError
from fractions import Fraction
it = _fail_neg([0, Fraction(2, 3), -1], "below zero")
print(next(it), next(it))
try:
    next(it)
except StatisticsError as e:
    print(e)
