# SPDX-License-Identifier: MIT
import pickle
class C:
    @classmethod
    def make(cls):
        return cls()
    def value(self):
        return 42

for p in range(6):
    make, value = pickle.loads(pickle.dumps((C.make, C().value), p))
    print(type(make()).__name__, value())
