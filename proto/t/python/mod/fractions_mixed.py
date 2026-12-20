# SPDX-License-Identifier: MIT
from fractions import Fraction as F

x = F(3, 2)
print(+x, x ** F(-2), 3 ** F(-2), F(4) ** F(1, 2))
print(x + 2j, x * 1j, x == complex(1.5), x < float("inf"), x == float("nan"))
