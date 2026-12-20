# SPDX-License-Identifier: MIT
import zlib, copy
for w in (-15, 15, 31):
    c = zlib.compressobj(wbits=w)
    head = c.compress(b'a') + c.flush(zlib.Z_SYNC_FLUSH)
    d = zlib.decompressobj(w)
    print(d.decompress(head), d.eof)
    c = copy.copy(c)
    tail = c.compress(b'b') + c.flush()
    print(d.decompress(tail), d.eof, zlib.decompress(head + tail, w))
