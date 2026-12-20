# SPDX-License-Identifier: MIT
import gzip, os, tempfile
with tempfile.TemporaryDirectory() as root:
    path = os.fsencode(root + '/data.gz')
    with gzip.GzipFile(path, 'wb') as f:
        f.write(b'abc')
    print(f.name == path, f.writable(), f.seekable())
    with gzip.GzipFile(path, 'rb') as f:
        print(f.peek(1)[:1], f.tell(), f.read())
    print(f.readable())
    try:
        f.fileno()
    except AttributeError:
        print('closed')
