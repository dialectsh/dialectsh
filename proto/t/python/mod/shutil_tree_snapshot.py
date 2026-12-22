# SPDX-License-Identifier: MIT
import os, shutil, tempfile
with tempfile.TemporaryDirectory() as root:
    with open(os.path.join(root, 'a'), 'w') as f:
        f.write('a')
    out = shutil.copytree(root, os.path.join(root, 'new', 'copy'))
    print(os.listdir(out))
