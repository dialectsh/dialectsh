# SPDX-License-Identifier: MIT
import zlib
for w in (-15, 15, 31):
    c = zlib.compressobj(wbits=w)
    s = c.compress(b'a') + c.compress(b'bc') + c.flush()
    print(zlib.decompress(s, w))
    d = zlib.decompressobj(w)
    print(d.decompress(s[:1]) + d.decompress(s[1:] + b'x') + d.flush(), d.eof, d.unused_data)
print(zlib.compress(b'hello').hex())
