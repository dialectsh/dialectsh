# SPDX-License-Identifier: MIT
import statistics as s
from decimal import Decimal
xs = [Decimal("1.2"), Decimal("2.4")]
for fn in (s.variance, s.pvariance, s.stdev, s.pstdev):
    result = fn(xs)
    print(type(result).__name__, result)
print(s.variance(xs, xbar=Decimal("2")))
for fn in (s.stdev, s.pstdev):
    try:
        fn([0, float("inf")])
    except ValueError:
        print("nonfinite")
