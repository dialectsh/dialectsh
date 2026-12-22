# SPDX-License-Identifier: MIT
import inspect

def sample(a, *rest, limit, **opts):
    print(inspect.getargs(sample.__code__))
    info = inspect.getargvalues(inspect.currentframe())
    print(inspect.formatargvalues(*info))
    print(inspect.formatargvalues(*info, formatvalue=lambda x: ': ' + str(x)))

sample(2, 3, limit=1, mode='x')
class Record:
    __slots__ = ('x',)
print(inspect.ismemberdescriptor(Record.x), inspect.isgetsetdescriptor(type(inspect.currentframe()).f_locals))
