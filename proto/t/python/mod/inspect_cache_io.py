# SPDX-License-Identifier: MIT
import functools
import io
import inspect

f = functools.lru_cache()(lambda: None)
for member in (f.cache_info, f.cache_clear, io.BufferedRandom.readable, io.BufferedReader):
    print(inspect.signature(member))
p = functools.partial(int)
print(inspect.ismethoddescriptor(p), inspect.isroutine(p))
