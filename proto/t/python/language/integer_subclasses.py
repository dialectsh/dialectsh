# SPDX-License-Identifier: MIT
"""Inherited descriptors, reflected arithmetic and unbounded indices."""


class Wide(int):
    pass


x = 2 ** 100
a = Wide(x)
print(a, int(a), float(a), bin(a))
print(a + x, x + a, a * a, a >> 100, a // -x, divmod(a, -7))
print(type(a) is Wide, type(a + 1) is int, isinstance(a, int), isinstance(x, int))
print(a == x, x == a, float(a) == a, a == float(a), a < x + 1)
print(a.bit_length(), a.bit_count(), int.bit_length(a), a.as_integer_ratio())
print(pow(a, Wide(7), Wide(19)), pow(x, a, 17), pow(-2, Wide(4), a))
print(list(enumerate("hi", a)))
print(hash(x), hash(a), hash(float(a)), len({x, a, float(a)}))
print("%d %x" % (a, a), f"{a:040d}")
print(a * 0.5, 0.5 * a, a + 0.0, 0.0 - a)
print(a.numerator, a.denominator, a.real, a.imag)


class Overridden(Wide):
    def __index__(self):
        return 2

    def __int__(self):
        return x + 1

    def __radd__(self, value):
        return value - x


b = Overridden(x)
print(int(b), hex(b), x + b, b + x, int.__index__(b))
