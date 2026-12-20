# SPDX-License-Identifier: MIT
import pickle
from pathlib import Path, PureWindowsPath
for p in (Path('/a/b'), PureWindowsPath('d:/dir/test')):
    q = pickle.loads(pickle.dumps(p))
    print(type(p) is type(q), p == q, hash(p) == hash(q), str(q))
