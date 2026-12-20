# SPDX-License-Identifier: MIT
"""Conversions, numeric equality and consistent dictionary lookups."""

x = 1 << 1000


class Index:
    def __index__(self):
        return x


class Key:
    def __hash__(self):
        return x

    def __eq__(self, other):
        return other == x


print(int(hex(x), base=16), pow(mod=91, exp=x, base=19))
print(x < float("inf"), x > float("-Infinity"), x <= float("NaN"), x != float("nan"))
print(int(Index()), float(Index()), hex(Index()), hash(Key()))
for a in (x, -x, x + 1, -x + 1, 1 << 89, (1 << 63) - 1):
    f = float(a)
    print(f, int(f), a == f, a > f, a <= f, hash(a), hash(f))
    print(type(a) is int, isinstance(a, int), type(f) is float)
    print(int(str(a)), int(hex(a), 0), int(oct(a), 0), int(bin(a), 0))
    print("%d %x" % (a, a), format(a, "#X"), f"{a:+#040x}")
    print(len({a, int(str(a)), f}), len({f, a}))
d = {x: 4, x + 1: 5, float(x): 6}
print(len(d), d[Key()], d[int(str(x))], d.pop(x + 1), d)
print(int("-zzzz_zzzz_zzzz_zzzz", 36), int("+" + "101" * 100, 4))
print((1 << 5000) / (1 << 4999), 1 / (1 << 1074), -1 / (1 << 1075))
print(len(str(10 ** 4300 - 1)), int("9" * 4300) == 10 ** 4300 - 1)
print(len(hex(int("f" * 5000, 16))))
for action in (lambda: str(10 ** 4300), lambda: int("1" * 4301),
               lambda: float(1 << 1024), lambda: (1 << 1024) / 1,
               lambda: int("1", x), lambda: chr(x), lambda: int(float("nan")),
               lambda: int(float("inf")), lambda: format(x, ".4")):
    try:
        action()
    except (ValueError, OverflowError) as exc:
        print(type(exc).__name__)

for invalid in [1, -2, 37, 2**80]:
    try:
        int(None, invalid)
    except Exception as err:
        print(type(err).__name__)
