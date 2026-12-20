# SPDX-License-Identifier: MIT
from decimal import Decimal as D, Context, InvalidOperation
c = Context(traps=[])
for left, right in [("sNaN8", "sNaN7"), ("1", "sNaN2"), ("NaN5", "1")]:
    c.clear_flags()
    print(c.fma(D(left), D(right), D("sNaN4")), c.flags[InvalidOperation])
