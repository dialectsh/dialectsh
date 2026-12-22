# SPDX-License-Identifier: MIT
import os
fd = os.open(os.devnull, os.O_RDONLY)
try:
    print(os.get_inheritable(fd))
    os.set_inheritable(fd, True)
    duplicate = os.dup(fd)
    try:
        print(os.get_inheritable(fd), os.get_inheritable(duplicate))
    finally:
        os.close(duplicate)
    os.set_inheritable(fd, False)
    print(os.get_inheritable(fd))
finally:
    os.close(fd)
