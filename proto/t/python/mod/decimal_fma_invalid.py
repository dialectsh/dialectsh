# SPDX-License-Identifier: MIT
from decimal import Decimal, Context, InvalidOperation
for a, b in [(0, "Inf"), ("-Infinity", "-0")]:
    ctx = Context(traps=[])
    print(ctx.fma(Decimal(a), Decimal(b), Decimal("sNaN17")), ctx.flags[InvalidOperation])
