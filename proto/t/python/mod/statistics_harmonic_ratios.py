# SPDX-License-Identifier: MIT
from statistics import harmonic_mean
from decimal import Decimal
print(harmonic_mean([3.5] * 5))
print(harmonic_mean([Decimal(15), Decimal(30), Decimal(60), Decimal(60)]))
print(harmonic_mean([1, 3], [False, True]))
