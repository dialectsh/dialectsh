# SPDX-License-Identifier: MIT
import copy, pickle
f = filter(None, [1, 0, 3])
print(next(f))
print(list(copy.deepcopy(f)), list(pickle.loads(pickle.dumps(f))), list(f))
