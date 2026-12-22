# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as root:
    path = os.path.join(root, 'sub', '.')
    os.makedirs(path)
    print(os.path.isdir(path))
    try:
        os.makedirs(path)
    except FileExistsError:
        print('exists')
