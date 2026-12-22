# SPDX-License-Identifier: MIT
from types import GenericAlias
import weakref
import gc


class Param:
    def __typing_subst__(self, value):
        return list[value]


p = Param()


class Nested:
    calls = 0

    @property
    def __parameters__(self):
        self.calls += 1
        if self.calls == 1:
            raise ValueError("unready")
        return (p,)

    def __getitem__(self, args):
        return tuple[args]


arg = Nested()
expr = GenericAlias(dict, (p, arg))
print(arg.calls)
try:
    expr[int]
except ValueError as exc:
    print(exc)
params = expr.__parameters__
print(arg.calls, params == (p,), params is expr.__parameters__)
print(expr[int], arg.calls)
print(next(iter(expr)).__parameters__ is params)


class Owner:
    pass


class Target:
    pass


Owner.val = Target
ref = weakref.ref(Owner.val)
del Target
del Owner.val
gc.collect()
print(ref() is None)
