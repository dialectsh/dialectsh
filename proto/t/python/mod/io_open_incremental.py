# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryDirectory() as root:
    path = os.path.join(root, 'text')
    with open(path, 'w', encoding='utf-7') as f:
        f.write('£\r\nline')
    with open(path, encoding='utf-7') as f:
        print(f.encoding, f.fileno() >= 0, list(f))
