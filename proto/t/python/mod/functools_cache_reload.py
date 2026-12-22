# SPDX-License-Identifier: MIT
import functools
import inspect
import sys

wrapped = functools.lru_cache()(lambda: None)
saved = sys.modules.pop("functools")
try:
    import functools
    print(inspect.signature(wrapped.cache_info), inspect.signature(wrapped.cache_clear))
finally:
    sys.modules["functools"] = saved
