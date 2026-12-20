# SPDX-License-Identifier: MIT
from decimal import Decimal as D
print(pow(D("-7e9000000"), D(3), D(59)))
print(pow(D(19), D("2e4500"), D(-87)))
