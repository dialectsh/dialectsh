# SPDX-License-Identifier: MIT
import copy
from decimal import Decimal
class Price(Decimal):
    def __init__(self, value):
        self.original = type(value).__name__
x = Price.from_float(1.25)
print(x, type(x).__name__, x.original)
d = Decimal(x)
print(type(d).__name__, type(copy.copy(x)).__name__, copy.deepcopy(d) is d)
print(type(x + x).__name__, Price(x) is x)
