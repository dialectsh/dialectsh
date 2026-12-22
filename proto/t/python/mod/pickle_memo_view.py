# SPDX-License-Identifier: MIT
from io import BytesIO
from pickle import Pickler, Unpickler
a, b = BytesIO(), BytesIO()
p, q = Pickler(a), Pickler(b)
value = [42]
p.dump(value)
print(p.memo.copy()[id(value)][1] is value)
q.memo = p.memo
p.memo.clear()
q.dump(value)
a.seek(0)
b.seek(0)
r, s = Unpickler(a), Unpickler(b)
first = r.load()
s.memo = r.memo
r.memo.clear()
print(first is s.load(), len(p.memo.copy()))
for stream in (q,s):
    try:
        stream.memo = None
    except TypeError as e:
        print(e)
    try:
        del stream.memo
    except TypeError as e:
        print(e)
