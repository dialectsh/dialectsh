# SPDX-License-Identifier: MIT
from functools import lru_cache

class Key:
    calls = 0

    def __hash__(self):
        self.calls += 1
        return 42

@lru_cache(maxsize=1)
def cached(key):
    return key.calls

a, b = Key(), Key()
for key in a, a, b, a:
    print(cached(key), a.calls, b.calls)
