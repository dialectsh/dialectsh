# SPDX-License-Identifier: MIT
from decimal import *

old = getcontext()
setcontext(Context(prec=4, Emin=-2, Emax=2))
for expr in [lambda: Decimal('bad'), lambda: Decimal(1)/0,
             lambda: Decimal(0)/0, lambda: Decimal(999)*999,
             lambda: Decimal('sNaN')+1]:
    try:
        expr()
    except DecimalException as ex:
        print(type(ex).__name__, ex)
print(getcontext())
with localcontext() as c:
    c.clear_flags()
    c.traps[FloatOperation] = True
    print(Decimal('1')==1.0, c.flags[FloatOperation])
    try:
        Decimal(0.5)
    except FloatOperation:
        print('float trapped')
    c.clear_traps()
    print(c.Etiny(), c.Etop(), c.create_decimal('1.23456'), c.create_decimal_from_float(0.1))
    print(c.add(2, 3), c.divide(1, 7), c.sqrt(2), c.power(5, -2))
    seq = ['-NaN1','-Inf','-0.0','0','1.00','1','Inf','NaN2','sNaN7']
    for i, s in enumerate(seq):
        x = Decimal(s)
        for t in seq:
            y = Decimal(t)
            c.clear_flags()
            print(x, y, x.compare(y), x.compare_total(y), x.min(y), x.max(y),
                  x+y, x*y, x/y, x//y, x%y, x**y, x.quantize(y), x==y, x<y)
    print(c)
print(getcontext())
setcontext(old)
print(getcontext() is old)
with localcontext() as c:
    for v in [[], [0], False, True]:
        c.traps[Inexact] = v
        print(c.traps[Inexact])
    c.clear_flags()
    for attempt in [lambda: Decimal(0.5, context=False),
                    lambda: Decimal('sNaN').quantize(1, rounding='UP'),
                    lambda: c.divide(1, '0'),
                    lambda: localcontext(prec=0)]:
        try:
            attempt()
        except (ValueError, TypeError) as err:
            print(type(err).__name__, any(c.flags.values()))
    c.clear_traps()
    print(divmod(Decimal(1), 0), c)
