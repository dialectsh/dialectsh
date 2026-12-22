# SPDX-License-Identifier: MIT
import statistics as s
from decimal import Decimal
print([s._integer_sqrt_of_frac_rto(x, 2) for x in (0, 1, 8, 9, 17, 18)])
print(s._decimal_sqrt_of_frac(2, 3))
print(s.stdev([Decimal(1), Decimal(2)]))
