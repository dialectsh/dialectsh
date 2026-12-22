# SPDX-License-Identifier: MIT
import gc, itertools, weakref
g = (x for x in [1, 2])
ref = weakref.ref(g)
it = itertools.islice(g, 1)
del g
print(list(it))
gc.collect()
print(ref() is None)
