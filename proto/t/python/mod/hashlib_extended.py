# SPDX-License-Identifier: MIT
import hashlib
for name in ('sha3_224','sha3_256','sha3_384','sha3_512','blake2s','blake2b'):
    h = hashlib.new(name, b'abc')
    print(h.hexdigest())
    copy = h.copy()
    copy.update(b'a' * 257)
    print(copy.hexdigest())
for f in (hashlib.shake_128, hashlib.shake_256):
    print(f(b'ab').hexdigest(180))
for f in (hashlib.blake2b, hashlib.blake2s):
    print(f(b'data', key=b'k', person=b'code', salt=b't', digest_size=13).hexdigest())
