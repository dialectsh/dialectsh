# SPDX-License-Identifier: MIT
import os, tempfile
print(os.fsencode(os.fsdecode(b'a\xff')))
with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, 'sample')
    f = os.open(p, os.O_CREAT | os.O_EXCL | os.O_RDWR, 0o600)
    print(os.write(f, b'ab'))
    os.close(f)
    f = os.open(p, os.O_WRONLY | os.O_APPEND)
    os.write(f, b'c')
    os.close(f)
    f = os.open(p, os.O_RDONLY)
    print(os.read(f, 10))
    os.close(f)
