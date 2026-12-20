# SPDX-License-Identifier: MIT
import zlib
b = zlib.compress(b'row')
d = zlib.decompressobj()
print(d.decompress(b + b), d.eof, d.unused_data == b)
