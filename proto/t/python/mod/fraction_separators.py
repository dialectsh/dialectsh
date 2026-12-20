# SPDX-License-Identifier: MIT
from fractions import Fraction
for s in ["1_0.0_5e+0_1", "3_0 / 4_5", "_3", "2__3", "4._3", "5e_2", "1_/2"]:
    try:
        print(Fraction(s))
    except ValueError as e:
        print(e)
