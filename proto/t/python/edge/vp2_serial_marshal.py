# SPDX-License-Identifier: MIT
import marshal

empty = ()
items = []
pair = (items, bytearray(b"abc"))
items.append(pair)
result = marshal.loads(marshal.dumps(pair))
print(result[0][0] is result, result[1], empty, len(()))
print(marshal.loads(marshal.dumps(memoryview(b"bytes"))))
for blob in (b"0", b"[\x01\0\0\x000", b"c"):
    try:
        marshal.loads(blob, allow_code=False)
    except (TypeError, ValueError) as exc:
        print(type(exc).__name__, exc)
try:
    marshal.dumps([compile("x", "", "eval")], allow_code=False)
except ValueError as exc:
    print(exc)
