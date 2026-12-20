# SPDX-License-Identifier: MIT
import binascii, hashlib
print(binascii.hexlify.__call__(b'ab'))
print(hashlib.blake2s.__name__, hashlib.blake2s(data=b'abc').hexdigest())
print(hashlib.new('sha256', string=b'abc').hexdigest())
