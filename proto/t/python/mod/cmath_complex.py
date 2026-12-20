# SPDX-License-Identifier: MIT
import cmath as c
print(c.sqrt(-4), c.isclose(c.exp(c.pi*1j), -1), c.polar(3+4j)[0])
print(c.isinf(c.infj), c.isnan(c.nanj), c.phase(1j) == c.pi/2)
print(c.isclose(c.sin(c.asin(2j)), 2j), c.isclose(c.log(8, 2), 3))
