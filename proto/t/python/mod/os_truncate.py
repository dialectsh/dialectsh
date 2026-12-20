# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as d:
    p = d + '/data'
    with open(p, 'w') as f:
        f.write('hello')
    os.truncate(p, 2)
    os.truncate(p, 4)
    with open(p, 'rb') as f:
        print(f.read())
    os.truncate(p, 0)
    print(os.path.getsize(p))
