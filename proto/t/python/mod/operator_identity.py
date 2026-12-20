# SPDX-License-Identifier: MIT
import operator as op
nan = float("nan")
print(op.countOf([nan, nan], nan), op.indexOf([nan], nan))
class Unknown:
    def __length_hint__(self):
        raise TypeError
print(op.length_hint(Unknown(), 4), "indexOf" in op.__all__)
try:
    op.iconcat(3, 5)
except TypeError as e:
    print(e)
