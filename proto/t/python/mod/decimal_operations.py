# SPDX-License-Identifier: MIT
from decimal import Decimal as D, localcontext, InvalidOperation
with localcontext(prec=4) as c:
    x = D(101)
    print(x.logical_invert(), x.logical_and(11), x.logical_or(11), c.logical_xor(x, 11))
    print(x.shift(-1), x.rotate(2), x.scaleb(2), x.logb(), c.copy_decimal(2))
    c.traps[InvalidOperation] = False
    print(x.shift(5), x.logical_or(2))
