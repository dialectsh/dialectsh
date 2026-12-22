# SPDX-License-Identifier: MIT
import os, shutil, tempfile, errno
from unittest.mock import patch
with tempfile.TemporaryDirectory() as root:
    src, dst = [os.path.join(root, x) for x in ('a', 'b')]
    with open(src, 'w') as f:
        f.write('hello')
    def copy(a, b):
        print('copied')
        return shutil.copyfile(a, b)
    with patch.object(os, 'rename', side_effect=OSError(errno.EXDEV, 'cross-device')):
        shutil.move(src, dst, copy_function=copy)
    print(os.path.exists(src), os.stat(dst).st_size)
