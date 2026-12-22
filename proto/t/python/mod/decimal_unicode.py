# SPDX-License-Identifier: MIT
from decimal import Decimal
for value in ('\u2003１２.５\u00a0', '١.٢e٣', '-NaN๓'):
    print(Decimal(value))
