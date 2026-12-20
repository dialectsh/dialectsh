# SPDX-License-Identifier: MIT
import hashlib, io
with open('/dev/null','rb') as f:
    print(f.readable(), f.writable(), f.fileno() >= 0)
    print(hashlib.file_digest(f,'sha256').hexdigest())
