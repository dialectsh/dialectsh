# SPDX-License-Identifier: MIT
from collections import ChainMap
class Index(dict):
    def __getitem__(self, key):
        print('read', key)
        return super().__getitem__(key.lower())
    def __contains__(self, key):
        return super().__contains__(key.lower())
c = ChainMap(Index(x=3), {'y': 2})
print(list(c), len(c), 'X' in c)
print(c.get('X'))
