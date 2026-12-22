# SPDX-License-Identifier: MIT
import itertools as it, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
for seq in (it.compress('abc', [1, 0, 1]), it.starmap(pow, [(2, 3), (3, 2)]),
            it.takewhile(bool, [1, 0, 1]), it.dropwhile(bool, [1, 0, 1]),
            it.filterfalse(None, [0, 1, 0])):
    print(next(seq), list(pickle.loads(pickle.dumps(seq))))
