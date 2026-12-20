# SPDX-License-Identifier: MIT
from decimal import Decimal as D, getcontext
import decimal
decimal.DefaultContext.prec = 3
print(D(1)/D(3))
