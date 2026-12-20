# SPDX-License-Identifier: MIT
from decimal import Decimal
x = Decimal("-1.25")
print(x.real is x, repr(x.imag), x.conjugate() is x, complex(x))
