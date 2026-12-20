# SPDX-License-Identifier: MIT
from fractions import Fraction as F
for x in [F(-1, 200), F(1999, 2), F(1, 3), F(10**30)]:
    for spec in ["+#18,", "z.2f", "012,.1%", ".2E", ".3g", ".24f"]:
        print(format(x, spec))
