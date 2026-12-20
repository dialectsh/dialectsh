# SPDX-License-Identifier: MIT
import hashlib, io
f = io.BytesIO(b'xyz')
f.seek(2)
print(hashlib.file_digest(f, 'sha256').hexdigest())
print(hashlib.file_digest(f, hashlib.blake2s).hexdigest())
