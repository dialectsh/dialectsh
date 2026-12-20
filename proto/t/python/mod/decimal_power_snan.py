# SPDX-License-Identifier: MIT
# three-argument power: a signalling NaN in any operand takes precedence
from decimal import Decimal, Context, InvalidOperation
ctx = Context(prec=9, traps=[])
cases = [("NaN7", "NaN5", "sNaN3"), ("NaN7", "sNaN5", "NaN3"), ("sNaN7", "sNaN5", "sNaN3"),
         ("NaN7", "NaN5", "NaN3"), ("1", "NaN5", "NaN3"), ("2", "3", "sNaN4"), ("2", "3", "NaN4")]
for x, y, z in cases:
    ctx.clear_flags()
    r = ctx.power(Decimal(x), Decimal(y), Decimal(z))
    print(x, y, z, "->", r, bool(ctx.flags[InvalidOperation]))
trap = Context(prec=9)
try:
    trap.power(Decimal("NaN1"), Decimal("2"), Decimal("sNaN2"))
except InvalidOperation:
    print("trapped")
