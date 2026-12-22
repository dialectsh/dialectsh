# SPDX-License-Identifier: MIT
import fileinput, os, tempfile
with tempfile.TemporaryDirectory() as root:
    path = os.path.join(root, 'script')
    with open(path, 'w') as f:
        f.write('hello\n')
    os.chmod(path, 0o700)
    with fileinput.FileInput(path, inplace=True) as src:
        for line in src:
            print(line.upper(), end='')
    with open(path) as f:
        print(f.read().strip(), oct(os.stat(path).st_mode & 0o777))
