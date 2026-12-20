# SPDX-License-Identifier: MIT
import struct
s = struct.Struct.__new__(struct.Struct)
for f in [lambda: s.iter_unpack(b'x'), lambda: s.format, s.__sizeof__, lambda: repr(s)]:
    try:
        f()
    except RuntimeError:
        print('uninitialized')
print(s.size)
