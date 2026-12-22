# SPDX-License-Identifier: MIT
import itertools, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
obj = itertools.product('ab', repeat=2)
print(next(obj), list(pickle.loads(pickle.dumps(obj))))
obj.__setstate__((0, 100))
print(next(obj))
