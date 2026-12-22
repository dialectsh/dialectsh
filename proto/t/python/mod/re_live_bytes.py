# SPDX-License-Identifier: MIT
import re
b = bytearray(b'abc')
it = re.finditer(b'[ab]', b)
m = next(it)
try:
    b.append(0)
except BufferError:
    print('held')
b[1] = 100
print(list(it))
b[:] = b'z'
print(m.group())
