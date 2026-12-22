# SPDX-License-Identifier: MIT
import itertools as it, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
for select in (it.combinations, it.combinations_with_replacement, it.permutations):
    obj = select('abc', 2)
    print(next(obj), list(pickle.loads(pickle.dumps(obj))))
