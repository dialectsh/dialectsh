# SPDX-License-Identifier: MIT
import pickle
for proto in (0, 2, 5):
    for it in (map(int, "123"), map(pow, [2,3,4], (2,3,2)), iter(range(4))):
        print(next(it))
        data = pickle.dumps(it, proto)
        print(b'itertools\nimap' in data, list(pickle.loads(data)), list(it))
