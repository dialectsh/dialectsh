# SPDX-License-Identifier: MIT
import pickle
class L(list): pass
class Z(complex): pass
class T(tuple): pass
for p in range(6):
    a = L([T((5,)), Z(1,2)])
    a.append(a if p >= 2 else None)
    x = pickle.loads(pickle.dumps(a, p))
    print(type(x) is L, type(x[0]) is T, type(x[1]) is Z, x[:2] == a[:2], x[2] is x)
