# SPDX-License-Identifier: MIT
import pickle
for p in range(6):
    a, b, c = pickle.loads(pickle.dumps(('abc'.index, list.__len__, {2}.__contains__), p))
    print(a('c'), b([3]), c(2))
