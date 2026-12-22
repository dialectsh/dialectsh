# SPDX-License-Identifier: MIT
import itertools as it, operator, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
for obj in (it.accumulate([None, None, None], operator.is_),
            it.accumulate(range(4), initial=3), it.islice(range(10), 1, 8, 3)):
    print(next(obj), list(pickle.loads(pickle.dumps(obj))))
try:
    it.islice([], 'bad')
except ValueError:
    print('invalid')
