# SPDX-License-Identifier: MIT
import math as m
print(m.isqrt(10**60), m.factorial(25), m.comb(100, 50), m.perm(10, 3))
print(m.gcd(12, 9), m.lcm(3, 5), m.log2(2**2000), m.prod(range(1, 5)))
print(m.frexp(12), m.modf(-1.5), m.ldexp(0.5, 3), m.fsum([1e20, 1, -1e20]))
print(m.hypot(3,4), m.dist([1,2], [4,6]), m.nextafter(1.,2.,steps=3))
print(m.ceil(1.2), m.trunc(-2.2), m.isclose(m.sin(m.pi/2), 1))
try:
    m.sqrt(-1)
except ValueError as e:
    print(e)
assert m.isclose(a=1, b=1.00000000001)
assert m.fma(2, 3, 4) == 10 and m.sumprod([2,3],[4,5]) == 23
try:
    m.fsum([1e308, 1e308])
except OverflowError as e:
    assert str(e) == "intermediate overflow in fsum"
else:
    assert False
assert m.sumprod([1.0000000000000002, -1.0], [0.9999999999999998, 1.0]) == -(2.0**-104)
assert m.ulp(0.) == m.nextafter(0.,1.)
assert m.isinf(m.inf) and m.isnan(m.nan) and m.isfinite(m.e)
assert m.log(8,2) == 3 and m.log10(100) == 2
assert m.copysign(2.,-0.) == -2 and m.fmod(-7,3) == -1
assert m.floor(-1.2) == -2 and m.pow(3,2) == 9.0
