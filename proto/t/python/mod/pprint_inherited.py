# SPDX-License-Identifier: MIT
from pprint import pformat
class Values(list):
    pass
class Flags(frozenset):
    pass
class Custom(set):
    def __repr__(self):
        return "preserve this"
for obj in (Values(range(4)), Flags(range(3)), frozenset(range(4)), Custom(range(5))):
    print(pformat(obj, width=6))
