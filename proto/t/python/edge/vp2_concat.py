# SPDX-License-Identifier: MIT
class Right:
    def __radd__(self, value):
        return "reflected"


for base in (tuple, list, str, bytes, bytearray):
    class Sequence(base):
        __add__ = base.__add__

    class Child(Sequence):
        pass

    print(Child() + Right())
    Sequence.__add__ = lambda self, other: NotImplemented
    print(Child() + Right())
    del Sequence.__add__
    for add in (lambda: Child() + Right(), lambda: base.__add__(base(), Right())):
        try:
            print(add())
        except TypeError:
            print("invalid concatenation")
    print(Child() + base())
