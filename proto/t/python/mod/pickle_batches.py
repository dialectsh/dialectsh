# SPDX-License-Identifier: MIT
import pickle
class Node: pass
for p in range(6):
    n = Node()
    n.back = frozenset([n])
    s = pickle.loads(pickle.dumps(n.back, p))
    print(next(iter(s)).back is s)
    x = [list(range(1001)), set(range(1001)), dict.fromkeys(range(1001))]
    print(pickle.loads(pickle.dumps(x, p)) == x)
try:
    pickle.loads(b'cbuiltins\nlist\n)\x81]b.')
except (pickle.UnpicklingError, AttributeError):
    print("bad state")
