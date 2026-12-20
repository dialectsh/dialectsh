# SPDX-License-Identifier: MIT
import pickle, pickletools
for proto in (4, 5):
    data = [b"a"*70000, [1, 2, 3], "z"*80000]
    raw = pickle.dumps(data, proto)
    sizes = [arg for op, arg, pos in pickletools.genops(raw) if op.name == "FRAME"]
    print(len(sizes), max(sizes) < 65536, pickle.loads(raw) == data)
