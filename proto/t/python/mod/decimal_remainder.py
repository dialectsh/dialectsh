# SPDX-License-Identifier: MIT
from decimal import Decimal as D, localcontext, InvalidOperation
with localcontext(prec=3) as c:
    for s in ("5", "7", "-7.0", "-6", "0.001"):
        print(D(s).remainder_near(-2), c.remainder_near(D(s), 2))
    c.traps[InvalidOperation] = False
    print(D(1999).remainder_near(2))
