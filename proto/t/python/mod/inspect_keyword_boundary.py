# SPDX-License-Identifier: MIT
from inspect import signature

def example(x=1, *, y):
    pass

for args in ((), (1,)):
    try:
        signature(example).bind(*args)
    except TypeError as exc:
        print(exc)
