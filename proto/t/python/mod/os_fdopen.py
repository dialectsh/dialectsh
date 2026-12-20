# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as d:
    fd, path = tempfile.mkstemp(dir=d)
    os.write(fd, b'a')
    with os.fdopen(fd, 'w') as f:
        print(f.name == fd)
        f.write('bc')
    with open(path) as f:
        print(f.read())
    try:
        os.close(fd)
    except OSError:
        print('closed')
