# SPDX-License-Identifier: MIT
from decimal import Decimal
import math
for x in ['NaN', '-NaN42']:
    print(math.copysign(1, float(Decimal(x))))
