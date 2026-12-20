# SPDX-License-Identifier: MIT
import os, glob
fd = os.open(os.devnull, os.O_RDONLY)
print(os.read(fd, 1))
os.close(fd)
print(os.fsencode("abc"))
print(glob.glob("*.missing", root_dir="nonexistent"))
