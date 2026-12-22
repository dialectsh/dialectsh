# SPDX-License-Identifier: MIT
import math
import pickle
import struct
from array import array

a = float("nan")
b = float(b"NaN")
for x in (a, b, math.nan, float.fromhex("nan")):
    print(x is x, x == x, x is a, id(x) == id(a), [x] == [a])
    print((x, 1) <= (a, 2), [x] >= [a], a in (x,), (x,) != (a,))
print(len({a, a, b}), {a: 1, b: 2}[a])
print((a, 1) < (a, 2), [a] == [a], [a] != [b])
for x in (a, b, float("-nan"), float.fromhex("-nan")):
    print(struct.pack(">d", x).hex(), math.copysign(1, x))
for raw in ("7ff8000000000001", "fff8778901234567", "7ff8000000000000"):
    x = struct.unpack(">d", bytes.fromhex(raw))[0]
    print(struct.pack(">d", pickle.loads(pickle.dumps(x))).hex())
    print(struct.pack(">d", array("d", [x])[0]).hex())
