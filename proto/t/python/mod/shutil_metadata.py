# SPDX-License-Identifier: MIT
import os, shutil, tempfile
with tempfile.TemporaryDirectory() as d:
    a, b = d + "/a", d + "/b"
    for path in (a, b):
        open(path, "wb").close()
    os.chmod(a, 0o640)
    os.utime(a, (100, 101))
    shutil.copymode(a, b)
    print(oct(os.stat(b).st_mode & 0o777))
    shutil.copystat(a, b)
    print(int(os.stat(b).st_mtime), shutil._destinsrc(d, b))
