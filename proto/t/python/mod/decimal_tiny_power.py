# SPDX-License-Identifier: MIT
try:
    import _pydecimal as dec
except ImportError:
    import decimal as dec
Context, Decimal = dec.Context, dec.Decimal
for mode in (dec.ROUND_CEILING, dec.ROUND_FLOOR):
    c = Context(prec=6, rounding=mode)
    for x in ("0.8", "1.2"):
        for y in ("1e-120", "-1e-120"):
            print(c.power(Decimal(x), Decimal(y)))
