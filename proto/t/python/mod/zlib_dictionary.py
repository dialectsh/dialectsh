# SPDX-License-Identifier: MIT
import zlib
history = b"abcdefghijk" * 20
encoded = bytes.fromhex("78bbd07357a91bce4c00d07357a9")
print(zlib.decompressobj(zdict=history).decompress(encoded) == history)
try:
    zlib.decompressobj(zdict=b"wrong").decompress(encoded)
except zlib.error:
    print("wrong dictionary")
c = zlib.compressobj(zdict=history)
data = c.compress(b"hello") + c.flush()
print(zlib.decompressobj(zdict=history).decompress(data))
