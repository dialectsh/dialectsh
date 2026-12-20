# SPDX-License-Identifier: MIT
from decimal import Decimal, Context
print(repr(Decimal("1.2").radix()), repr(Context(prec=1).radix()))
