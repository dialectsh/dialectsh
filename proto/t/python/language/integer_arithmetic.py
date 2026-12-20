# SPDX-License-Identifier: MIT
"""Cross the Lua integer bounds in both directions and preserve all bits."""

lo, hi = -9223372036854775808, 9223372036854775807
print(-(lo - 1), -lo, abs(lo), hi + 1, (hi + 2) - 3, lo * -1, lo // -1)
print(lo * lo, lo + lo, hi * 2, hi * -2, lo // hi, divmod(lo, -1))
print(0x8000_0000_0000_0000, -0Xffff_ffff_ffff_ffff, 0o4000000000000000000000)
print(0b1_00000000_00000000_00000000_00000000_00000000_00000000_00000000_00000000)
x = 8828836762528939431739582343811323270798939763943
y = 120938152186134785248892879505
for a in (x, -x, hi, lo, -1, 0):
    for b in (y, -y, hi + 1, lo - 1, 1, -3):
        q, r = divmod(a, b)
        assert q == a // b and r == a % b and a == q * b + r
        print(a + b, a - b, a * b, q, r, a / b)
        print(~a, a ^ b, a & b, a | b)
    for shift in (0, 1, 29, 30, 31, 63, 64, 90, 150, 500):
        print(a >> shift, a << shift)
        assert (a << shift) >> shift == a
    print(a >> x, a.bit_length(), a.bit_count(), a.as_integer_ratio())
print((-2) ** 65, 17 ** 100, 2 ** -3, pow(-1, x), 0 << x)
print(pow(17, -3, -1000), pow(-37, x, y), pow(y, 10, -x))
for action in (lambda: x // 0, lambda: x % 0, lambda: 5 >> -x,
               lambda: pow(6, -1, 15), lambda: pow(1, x, 0)):
    try:
        action()
    except (ZeroDivisionError, ValueError, OverflowError) as exc:
        print(type(exc).__name__)
