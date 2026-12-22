# SPDX-License-Identifier: MIT
from abc import abstractmethod
from contextlib import contextmanager
from functools import partialmethod, singledispatchmethod

class Pool:
    @singledispatchmethod
    @classmethod
    @contextmanager
    def lease(cls, item: int):
        """Check out a resource."""
        yield item

    @abstractmethod
    def acquire(self, n):
        pass
    one = partialmethod(acquire, 1)

print(Pool.one.__isabstractmethod__)
print(Pool.lease.__name__, Pool.lease.__doc__, Pool.lease.__annotations__)
with Pool.lease(3) as resource:
    print(resource)
method = Pool.lease
method.note = 7
print(method.note, hasattr(Pool.lease, "note"))
