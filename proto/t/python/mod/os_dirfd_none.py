# SPDX-License-Identifier: MIT
import os
fd = os.open(path=os.devnull, flags=os.O_RDONLY, dir_fd=None)
try:
    print(os.read(fd, 1))
finally:
    os.close(fd)
