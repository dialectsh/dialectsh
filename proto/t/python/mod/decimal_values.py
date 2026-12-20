# SPDX-License-Identifier: MIT
import json
from decimal import *
from fractions import Fraction

for value in ['-0.00','1E+8','0.00120','1.235e-9','-999999.50','0e4','1.0000',
              '-Infinity','+Inf','-nan0023','sNaN7',(1,(0,1,2,0),-2),-132,True,0.1]:
    x = Decimal(value)
    print(repr(x), x.as_tuple(), x.adjusted(), x.number_class(), bool(x))
    print(x.is_signed(), x.is_finite(), x.is_infinite(), x.is_nan(), x.is_snan(),
          x.is_qnan(), x.is_normal(), x.is_subnormal(), x.is_zero())
    print(x.copy_abs(), x.copy_negate(), x.copy_sign(1), x.to_eng_string())
    for spec in ['', 'f', '.2f', 'e', '.3E', '.3g', 'G', '+.1%', '015,.2f', '*^16', 'z.1f']:
        print(spec, format(x, spec), '|')
    if x.is_finite():
        print(int(x), float(x), round(x), x.as_integer_ratio(), hash(x))
        print(x.to_integral_value(rounding=ROUND_UP))
print(json.loads('[1.23, -4.560, 1e-8]', parse_float=Decimal))
for y in [0, 1, 0.5, 0.1, Fraction(1,2), Fraction(2,3)]:
    x = Decimal('0.5')
    print(x == y, y == x, x < y, y < x, x >= y, y >= x, hash(x)==hash(y))
print(Decimal.from_float(0.1), Decimal.from_float(-0.0))
print(Decimal(2)**Decimal('0.5'),Decimal('4')**Decimal('0.5'))
print(pow(Decimal(5), 117, 19))
with localcontext(prec=50, capitals=0):
    print(Decimal('1e-7'), Decimal('2').sqrt(), Decimal('2').ln(), Decimal(2).log10(), Decimal(1).exp())
with localcontext(prec=6):
    for text in ['1E+1', '10.0', '0.00100', '-1', '1.002']:
        x = Decimal(text)
        print(x**20000, x**-20000)
    print(Decimal('1e1000') + 1, Decimal('1e-1000') - 1)
    print(Decimal('2.25').sqrt(), Decimal('1.00000000000000001').ln())
