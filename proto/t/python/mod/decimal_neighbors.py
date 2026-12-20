# SPDX-License-Identifier: MIT
from decimal import Decimal as D, localcontext
with localcontext(prec=3, Emin=-2, Emax=2) as c:
    for s in ("0", "1", "-10", "0.001", "1.234", "999", "-Infinity"):
        x = D(s)
        print(x.next_minus(), c.next_plus(x))
    print(D("-0").next_toward(0), c.next_toward(1, 0))
