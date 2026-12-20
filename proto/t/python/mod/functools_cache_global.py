# SPDX-License-Identifier: MIT
import functools, pickle
@functools.lru_cache(maxsize=1)
def increment(n): return n+1
print(pickle.loads(pickle.dumps(increment)) is increment)
increment(1)
increment(1)
print(increment.cache_info() == functools._CacheInfo(1,1,1,1))
