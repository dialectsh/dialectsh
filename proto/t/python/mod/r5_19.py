# SPDX-License-Identifier: MIT
import tempfile
with tempfile.SpooledTemporaryFile(mode='w+', newline='\r\n') as f:
    f.write('x\n')
    f.seek(0)
    print(repr(f.read()))

with tempfile.SpooledTemporaryFile(mode='w+', max_size=3, newline='\r\n') as f:
    f.write('é\n')
    print(f._rolled, f.tell())
    f.seek(0)
    print(repr(f.read()))
