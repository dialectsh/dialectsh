# SPDX-License-Identifier: MIT
print('# SPDX-License-Identifier: MIT')
from collections.abc import Generator, Iterable, Sized, Container
class Empty(Iterable):
    def __iter__(self):
        return super().__iter__()
class Size(Sized):
    def __len__(self):
        return super().__len__()
class Contains(Container):
    def __contains__(self, value):
        return super().__contains__(value)
print(list(Empty()), len(Size()), 1 in Contains())
class Gen(Generator):
    def send(self, value):
        return value
    def throw(self, typ, val=None, tb=None):
        return super().throw(typ, val, tb)
g = Gen()
print(iter(g) is g, next(g), g.send(2), g.close())
for typ, val in ((ValueError, None), (ValueError, 'message'),
                 (ValueError, ValueError('existing')), (StopIteration(), None)):
    try:
        g.throw(typ, val)
    except BaseException as exc:
        print(type(exc).__name__, repr(str(exc)))
class Ignores(Gen):
    def throw(self, *args):
        return None
try:
    Ignores().close()
except RuntimeError as exc:
    print(str(exc))
