# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryFile() as f:
    f.write(b'abc')
    f.flush()
    fd = f.fileno()
    print(os.stat(fd).st_size, os.fstat(fd).st_ino == os.stat(fd).st_ino)
    print(os.stat in os.supports_fd)
