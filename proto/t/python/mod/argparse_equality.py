# SPDX-License-Identifier: MIT
from argparse import Namespace
class Derived(Namespace): pass
class Record:
    def __eq__(self, value):
        return value.x == 1
n = Namespace(x=1)
print(n == Derived(x=1), n == Record(), n.__eq__(1) is NotImplemented)
