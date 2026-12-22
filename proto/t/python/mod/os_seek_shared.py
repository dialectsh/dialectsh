# SPDX-License-Identifier: MIT
import os, tempfile
with tempfile.TemporaryFile() as f:
    f.write(b'abc')
    f.flush()
    other = os.dup(f.fileno())
    try:
        print(os.lseek(other, 1, os.SEEK_SET), os.read(f.fileno(), 2))
    finally:
        os.closerange(other, other + 1)
