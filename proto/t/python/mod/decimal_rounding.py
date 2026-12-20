# SPDX-License-Identifier: MIT
from decimal import *

def report(value):
    print(value, ','.join(s.__name__ for s, flag in c.flags.items() if flag) or '-')
    c.clear_flags()

modes = [ROUND_UP, ROUND_DOWN, ROUND_FLOOR, ROUND_CEILING,
         ROUND_HALF_EVEN, ROUND_HALF_DOWN, ROUND_HALF_UP, ROUND_05UP]
values = ['1.255', '-0.00500', '3', '95.5', '0.000034', '0.00',
          '-2.500', '1E+4', '9999', '-0.00', '1.00001', '0.12345']
for i, mode in enumerate(modes):
    with localcontext(prec=2+i%4, rounding=mode, Emin=-3, Emax=3, clamp=i%2, traps=[]) as c:
        print(c)
        report(Decimal('1.00') ** Decimal('0.5'))
        for j, text in enumerate(values):
            x = Decimal(text)
            y = Decimal(values[(j*5+i+1) % len(values)])
            print(x, y)
            report(x+y)
            report(x-y)
            report(x*y)
            report(x/y)
            report(divmod(x, y))
            report(x ** (j%7-3))
            report(x.quantize(Decimal('0.01')))
            report(x.to_integral_exact())
            report(x.normalize())
            report(x.fma(y, Decimal('-1.1')))
            report(x.sqrt())
            report(x.ln())
            report(x.log10())
            report(x.exp())
