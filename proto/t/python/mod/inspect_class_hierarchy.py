# SPDX-License-Identifier: MIT
import inspect

class Left: pass
class Right: pass
class Both(Left, Right): pass

def names(tree):
    return [names(item) if isinstance(item, list) else item[0].__name__
            for item in tree]

for once in (False, True):
    print(names(inspect.getclasstree([Right, Left, Both, Left], unique=once)))
