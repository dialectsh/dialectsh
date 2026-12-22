# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as root:
    path = os.path.join(root, 'child')
    os.mkdir(path)
    with os.scandir(root) as rows:
        item = next(rows)
    ino = os.stat(path).st_ino
    os.rmdir(path)
    print(item.inode() == ino, item.is_junction())
    for cls in (type(rows), type(item)):
        try:
            cls()
        except TypeError:
            print('not constructible')
