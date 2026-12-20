# SPDX-License-Identifier: MIT
import hashlib
for name in 'md5 sha1 sha224 sha256 sha384 sha512'.split():
    f = getattr(hashlib,name)
    a = f(b'ab')
    b = a.copy()
    a.update(b'c')
    b.update(bytes(range(256)))
    print(name in hashlib.algorithms_available, a.name, a.block_size, a.digest_size)
    print(f().hexdigest(), a.hexdigest(), b.digest().hex())
    print(hashlib.new(name.upper(), b'x'*(a.block_size-7)).hexdigest())
try:
    hashlib.sha1('abc')
except TypeError as e:
    print(e)
