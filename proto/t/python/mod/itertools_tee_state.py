# SPDX-License-Identifier: MIT
import copy, itertools, pickle, warnings, weakref
warnings.simplefilter('ignore', DeprecationWarning)
a, b = itertools.tee(range(70))
list(itertools.islice(a, 65))
print(list(copy.copy(a)), next(b), weakref.proxy(b).__class__.__name__)
c, d = pickle.loads(pickle.dumps((a, b)))
print(list(c), sum(d), list(type(b)(a)), sum(b))
