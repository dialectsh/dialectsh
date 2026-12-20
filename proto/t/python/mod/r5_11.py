# SPDX-License-Identifier: MIT
import zlib
b = zlib.compress(b'row', wbits=31)
b = b[:3] + b'\x02' + b[4:10] + b'\x00\x00' + b[10:]
try:
    print(zlib.decompress(b, 31))
except zlib.error:
    print('zlib.error')
