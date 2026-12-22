# SPDX-License-Identifier: MIT
import itertools, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
groups = itertools.groupby('aabb')
key, first = next(groups)
print(key, list(pickle.loads(pickle.dumps(first))))
key, second = next(groups)
print(list(pickle.loads(pickle.dumps(first))), key, list(second))
class Key:
    def __eq__(self, other):
        print('compare')
        return False
print([list(part) for _, part in itertools.groupby('ab', lambda x: Key())])
