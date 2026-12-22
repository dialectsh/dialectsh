# SPDX-License-Identifier: MIT
import itertools, pickle, copy, warnings
warnings.simplefilter('ignore', DeprecationWarning)
it = itertools.chain.from_iterable(('ab', 'cd'))
print(next(it), list(copy.deepcopy(it)), list(pickle.loads(pickle.dumps(it))))
print(list(it))
