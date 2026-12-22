# SPDX-License-Identifier: MIT
import itertools, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
it = itertools.cycle('abc')
for _ in range(5):
    print(next(it), ''.join(itertools.islice(pickle.loads(pickle.dumps(it)), 4)))
