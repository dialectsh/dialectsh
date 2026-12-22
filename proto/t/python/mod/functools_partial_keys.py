# SPDX-License-Identifier: MIT
from functools import partial
p = partial(dict)
class Key:
    def __str__(self):
        p.keywords[self] = 8
        return 'key'
p.keywords[Key()] = 3
print('key=3' in repr(p))
try:
    p()
except TypeError as exc:
    print(exc)
