# SPDX-License-Identifier: MIT
import tempfile, io
with tempfile.SpooledTemporaryFile(8) as f:
    print(isinstance(f, io.IOBase), f._rolled)
    f.write(b'abc')
    f.truncate(12)
    print(f._rolled, f.tell())
    f.seek(0)
    print(f.read())
    f.seek(0)
    b = bytearray(3)
    print(f.readinto(b), bytes(b))
