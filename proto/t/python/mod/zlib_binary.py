# SPDX-License-Identifier: MIT
import zlib
for checksum in (zlib.crc32, zlib.adler32):
    for seed in (-1, 0, 1, 2**64+1):
        first = checksum(b'hello',seed)
        print(checksum(b'',seed), first, checksum(b' world',first), checksum(b'hello world',seed))
