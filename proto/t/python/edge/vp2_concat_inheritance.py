# SPDX-License-Identifier: MIT
class Right:
    def __radd__(self, value):
        return "right"


def probe(cls):
    try:
        print(cls.__name__, cls() + Right())
    except TypeError:
        print(cls.__name__, "type error")


for name in ("__add__", "__radd__"):
    class Base(str):
        pass

    class Explicit(Base):
        __add__ = str.__add__

    class Child(Explicit):
        pass

    setattr(Base, name, lambda self, other: NotImplemented)
    for cls in (Base, Explicit, Child):
        probe(cls)
    delattr(Base, name)

    class Late(Base):
        __add__ = str.__add__

    for cls in (Base, Explicit, Child, Late):
        probe(cls)
