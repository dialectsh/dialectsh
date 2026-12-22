# SPDX-License-Identifier: MIT
import typing

def example():
    class Entry[T]:
        tag = "row"
        __internal__ = True
    alias = Entry[str]
    print(repr(alias).endswith("example.<locals>.Entry[str]"))
    print("tag" in dir(alias), "__internal__" in dir(alias))
    first = typing.List[alias]
    for clear in typing._cleanups:
        clear()
    print(first == typing.List[alias], first is typing.List[alias])

example()
