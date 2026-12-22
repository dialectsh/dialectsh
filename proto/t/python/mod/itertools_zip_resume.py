# SPDX-License-Identifier: MIT
import itertools, pickle, warnings
warnings.simplefilter('ignore', DeprecationWarning)
for obj in (zip('ab', '12', strict=True), itertools.zip_longest('a', '12', fillvalue=0)):
    print(next(obj), list(pickle.loads(pickle.dumps(obj))))
