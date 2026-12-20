# SPDX-License-Identifier: MIT
from contextlib import contextmanager
class Manager:
    @contextmanager
    def scope(self, *, number):
        yield self, number

obj = Manager()
with obj.scope(number=4) as (value, n):
    print(value is obj, n)
