# SPDX-License-Identifier: MIT
import pickle

for value in (range(2, 8, 2), {1}, frozenset([1]), slice(1, 2, 3)):
    print(pickle.dumps(value, 2))
