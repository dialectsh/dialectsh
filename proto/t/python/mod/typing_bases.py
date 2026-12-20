# SPDX-License-Identifier: MIT
import typing as t
import collections.abc as abc

class Example(t.Any):
    def __init__(self, value):
        self.value = value

class Base(t.Iterable):
    pass

print(Example, issubclass(Example, t.Any), Example(4).value)
print(Base.__bases__ == (abc.Iterable, t.Generic), Base.__orig_bases__ == (t.Iterable,))
for base in (t.Final, t.Final[int], type(t.Final), type(t.Final[int])):
    try:
        class Child(base):
            pass
    except TypeError as exc:
        print(exc)
