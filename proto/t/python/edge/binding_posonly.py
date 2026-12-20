# SPDX-License-Identifier: MIT
def capture(x, /, y=8, *rest, flag=True, **extra):
    print(x)
    print(y)
    print(rest)
    print(flag)
    print(extra["x"])


capture(*(1, 2, 3, 4), **{"x": False, "flag": None})
