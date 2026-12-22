# SPDX-License-Identifier: MIT
import pickle

class Entry:
    def __getattr__(self, key):
        raise AssertionError(key)

print(type(pickle.loads(pickle.dumps(Entry(), 2))).__name__)
