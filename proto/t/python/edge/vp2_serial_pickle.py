# SPDX-License-Identifier: MIT
import io
import pickle

reader = pickle.Unpickler(io.BytesIO(b"]q\x05.}q\x02."))
memo = reader.memo
first = reader.load()
print(memo.copy())
second = reader.load()
snapshot = memo.copy()
print(snapshot, snapshot[5] is first, snapshot[2] is second)
memo.clear()
print(snapshot, reader.memo.copy())
for op in (0x8D, 0x8E, 0x95, 0x96):
    try:
        pickle.loads(bytes([op]) + (2**63).to_bytes(8, "little"))
    except OverflowError as exc:
        print(exc)
