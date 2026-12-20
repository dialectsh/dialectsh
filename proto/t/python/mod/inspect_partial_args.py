# SPDX-License-Identifier: MIT
from functools import partial
from inspect import signature


def pack(a, /, b, c=0, *items, flag=True, **extra):
    pass


print(signature(partial(pack, 1, b=False, flag=None)))
print(signature(partial(pack, 1, 2, extra=5)))
try:
    signature(partial(pack, 1, 2, b=3))
except ValueError:
    print("duplicate")
