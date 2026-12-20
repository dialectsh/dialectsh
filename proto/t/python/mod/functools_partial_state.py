# SPDX-License-Identifier: MIT
from functools import partial
import pickle
p = partial(int, '10', base=2)
p.note = 'binary'
q = pickle.loads(pickle.dumps(p))
print(repr(q), q(), q.note)
q.__setstate__((str, (12,), None, None))
print(q(), q.__dict__)
