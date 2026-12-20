# SPDX-License-Identifier: MIT
from fractions import Fraction as F
import math

v = F(-5, 2)
print(round(v), math.trunc(v), math.floor(v), math.ceil(v), v.is_integer())
print(round(F(-25, 100), 1), round(F(250), -2))
print(divmod(v, F(2, 3)), divmod(3, v))
