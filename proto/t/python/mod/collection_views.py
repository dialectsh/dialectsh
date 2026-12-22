# SPDX-License-Identifier: MIT
print("# SPDX-License-Identifier: MIT")
from collections.abc import MappingView, KeysView, ItemsView, ValuesView
mapping = {'a': 1, 'b': 2}
for cls in (MappingView, KeysView, ItemsView, ValuesView):
    view = cls(mapping)
    print(repr(view), len(view))
    mapping['c'] = 3
    print(len(view))
    del mapping['c']
for cls, present, missing in ((KeysView, 'a', 'z'),
                              (ItemsView, ('a', 1), ('a', 9)),
                              (ValuesView, 1, 9)):
    view = cls(mapping)
    print(list(view), present in view, missing in view)
nan = float('nan')
for cls, value in ((ItemsView, ('x', nan)), (ValuesView, nan)):
    print(value in cls({'x': nan}))

import inspect
from collections.abc import Generator
print(inspect.signature(MappingView.__init__))
print(inspect.signature(Generator.close))
