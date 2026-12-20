# SPDX-License-Identifier: MIT
import pickle
class Items:
    def __reduce__(self): return (list, (), None, iter([1, 2]))
for p in range(6):
    print(pickle.loads(pickle.dumps(Items(), p)))
print(pickle.loads(pickle.dumps(FileNotFoundError, 2)) is OSError)
print(pickle.loads(pickle.dumps(FileNotFoundError, 2, fix_imports=False)) is FileNotFoundError)
