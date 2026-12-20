# SPDX-License-Identifier: MIT
class Plain:
    pass

class Limited:
    __slots__ = ('x',)

for obj in (Plain(), Limited()):
    for read in (lambda: obj.x, lambda: getattr(obj, 'x'), lambda: delattr(obj, 'x')):
        try:
            read()
        except AttributeError as exc:
            print(exc)
