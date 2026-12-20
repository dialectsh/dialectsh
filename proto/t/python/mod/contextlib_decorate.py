# SPDX-License-Identifier: MIT
from contextlib import contextmanager

@contextmanager
def around(value):
    print(value)
    yield
    print('done')

class C:
    @around('enter')
    def f(self, n):
        return n > 0

print(C().f(1), C().f(0))
