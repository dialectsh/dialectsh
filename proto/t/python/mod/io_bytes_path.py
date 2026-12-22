# SPDX-License-Identifier: MIT
import os, tempfile

with tempfile.TemporaryDirectory() as folder:
    path = os.fsencode(folder) + b'/data'
    class Destination:
        def __fspath__(self):
            return path
    try:
        open(path)
    except FileNotFoundError as e:
        print(e.filename == path)
    with open(Destination(), 'wb') as f:
        print(f.name == path, f.write(b'bytes'))
    with open(path, 'rb') as f:
        print(f.name == path, f.read())
