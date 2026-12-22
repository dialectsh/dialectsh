# SPDX-License-Identifier: MIT
import pickle
from io import BytesIO

out = BytesIO()
p = pickle.Pickler(out, 1)
print(p.bin, p.fast)
p.bin = 0
p.fast = True
for value in ("bad", 1 << 100):
    try:
        p.fast = value
    except Exception as exc:
        print(type(exc).__name__, p.fast)
item = [42]
p.dump([item, item])
a, b = pickle.loads(out.getvalue())
print(out.getvalue(), a is b)
item.append(item)
try:
    p.dump(item)
except ValueError:
    print("cycle")
