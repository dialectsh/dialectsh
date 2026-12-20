# SPDX-License-Identifier: MIT
import os, tempfile
fd, path = tempfile.mkstemp()
try:
    with open(fd, 'w', encoding='utf-8') as f:
        print(f.fileno() == fd)
        f.write('ok')
    with open(path) as f:
        print(f.read())
finally:
    os.unlink(path)
