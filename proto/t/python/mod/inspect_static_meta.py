# SPDX-License-Identifier: MIT
from inspect import getattr_static
from typing import Protocol, runtime_checkable

class Meta(type):
    @property
    def __mro__(cls):
        raise AssertionError

    @property
    def __dict__(cls):
        raise AssertionError

class Item(metaclass=Meta):
    value = 7

print(getattr_static(Item(), "value", None), getattr_static(Item, "value", None))

@runtime_checkable
class Handler(Protocol):
    def __call__(self): ...

def run(): pass
print(isinstance(run, Handler), getattr_static(run, "missing", None))
