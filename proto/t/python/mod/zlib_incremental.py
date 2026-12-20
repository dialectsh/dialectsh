# SPDX-License-Identifier: MIT
import zlib
d = zlib._ZlibDecompressor()
print(d.needs_input, d.decompress(zlib.compress(b'hello') + b'end', 2))
print(d.needs_input, d.eof, d.decompress(b''))
print(d.needs_input, d.eof, d.unused_data)
try:
    d.decompress(b'')
except EOFError:
    print('done')
