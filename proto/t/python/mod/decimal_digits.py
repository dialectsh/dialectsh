# SPDX-License-Identifier: MIT
import sys
from decimal import Decimal
old = sys.get_int_max_str_digits()
sys.set_int_max_str_digits(640)
for f in (lambda: int('2'*641), lambda: str(10**640), lambda: sys.set_int_max_str_digits(639)):
    try:
        f()
    except ValueError:
        print(sys.get_int_max_str_digits())
sys.set_int_max_str_digits(5000)
print(len(str(int(Decimal('1E+4500')))))
sys.set_int_max_str_digits(old)
