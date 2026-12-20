# SPDX-License-Identifier: MIT
import pickle
class Recursive:
    def __reduce__(self): return (Recursive, (self,))
try:
    pickle.dumps(Recursive())
except RecursionError:
    print("recursive reduction")
