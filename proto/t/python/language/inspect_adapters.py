# SPDX-License-Identifier: MIT
import functools
import inspect


def values():
    yield 1


async def coro():
    return 2


async def async_values():
    yield 3


class Adapters:
    values = functools.partialmethod(values)
    coro = functools.partialmethod(coro)
    async_values = functools.partialmethod(async_values)


for predicate, target, name in (
    (inspect.isgeneratorfunction, values, 'values'),
    (inspect.iscoroutinefunction, coro, 'coro'),
    (inspect.isasyncgenfunction, async_values, 'async_values'),
):
    print(predicate(functools.partial(functools.partial(target))))
    print(predicate(getattr(Adapters, name)))
    print(predicate(getattr(Adapters(), name)))


@inspect.markcoroutinefunction
def factory():
    return coro()


print(inspect.iscoroutinefunction(factory))
print(inspect.iscoroutinefunction(functools.partial(factory)))

class Marked:
    @inspect.markcoroutinefunction
    @classmethod
    def class_factory(cls):
        return coro()

    @inspect.markcoroutinefunction
    @staticmethod
    def static_factory():
        return coro()


from unittest.mock import Mock
print(inspect.iscoroutinefunction(Marked.class_factory))
print(inspect.iscoroutinefunction(Marked.static_factory))
print(inspect.iscoroutinefunction(Mock()))
