# SPDX-License-Identifier: MIT
from inspect import getcallargs

def f(a, b, c, *, key):
    pass

for args, kw in [((), {}), ((1,), {"a": 2}), ((1, 2, 3), {}), ((1, 2, 3, 4), {"key": 0})]:
    for fn, items in [(f, args), (getcallargs, (f, *args))]:
        try:
            fn(*items, **kw)
        except TypeError as exc:
            print(exc)
