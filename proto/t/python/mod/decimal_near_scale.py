# SPDX-License-Identifier: MIT
from decimal import Decimal
for value in ("5E2", "-3.1", "3E-7"):
    print(Decimal(value).remainder_near(Decimal("70000.000")))
