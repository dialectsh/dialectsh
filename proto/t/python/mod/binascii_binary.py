# SPDX-License-Identifier: MIT
import binascii as b, zlib
s = bytes(range(256))
print(b.hexlify(s[:10], b':', 2), b.a2b_hex("00FF"))
print(b.a2b_base64(b.b2a_base64(s)) == s)
print(b.crc32(s), zlib.crc32(s, -1), zlib.adler32(s))
