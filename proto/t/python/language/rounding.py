# SPDX-License-Identifier: MIT
for x in [False, True, 0, 15, 25, -35, -45, -(2**63), 2**64 - 1, 25 * 10**75, -35 * 10**75, 2**521 - 1]:
    print(round(x), round(x, None), round(number=x, ndigits=False), x.__round__(5))
    print(x.__getnewargs__(), x.__ceil__(), x.__floor__(), x.__trunc__())
    print([round(x, n) for n in [-1, -2, -76, -1000, 2**100]])

for x in [0.0, -0.0, 0.5, 1.5, -2.5, -3.5, 25., -35., 2.675, -1.225, 562949953421312.5, 1.4e-315, -5e-324]:
    print(round(x), round(x, None), x.__round__(None), type(round(x, 0)))
    print([round(x, n).hex() for n in [-2**100, -1, 0, 1, 2, 315, 323, 2**100]])

for x in [float("inf"), float("-inf"), float("nan"), 1.6e308, -1.7e308]:
    for n in [None, -308, -309, 0, 0.5]:
        try:
            print(round(x, n))
        except Exception as e:
            print(type(e).__name__)


class Digits:
    def __index__(self):
        return -1


class Handler:
    def __round__(self, *args):
        return args


class F(float):
    def __round__(self, *args):
        return "float", super().__round__(*args)


class I(int):
    def __round__(self, *args):
        return "int", super().__round__(*args)


d = Digits()
print(round(35, d), round(-35., ndigits=d), round(F(15.0), d), round(I(25), d))
h = Handler()
h.__round__ = lambda *args: 42
print(round(h), round(h, None), round(h, "custom"), round(h, False))
for op in [lambda: round("1"), lambda: round(1j), lambda: round(1, 2.0), lambda: round(1., "3"),
           lambda: (1).__round__(None), lambda: (2.5).__round__(ndigits=0), lambda: round(ndigits=1)]:
    try:
        print(op())
    except Exception as e:
        print(type(e).__name__)
