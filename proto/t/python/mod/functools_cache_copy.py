# SPDX-License-Identifier: MIT
import copy, functools
f = functools.lru_cache()(functools.partial(pow, 2))
print(f(4), copy.copy(f) is f, copy.deepcopy(f) is f)
