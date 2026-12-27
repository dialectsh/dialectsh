# SPDX-License-Identifier: MIT
# Under ulimit -f 200 (blocks of 512 or 1024 bytes): cutting needs no writing, also of a file that stays longer than
# the limit; extending past the limit is EFBIG. big is there, 1200000 bytes long.
import os, resource
limit = resource.getrlimit(resource.RLIMIT_FSIZE)[0]
def size(n):
    try:
        with open("f", "r+b") as f:
            f.truncate(n)
        print("done", os.path.getsize("f") == n)
    except OSError as e:
        print("errno", e.errno)
with open("big", "r+b") as f:
    f.truncate(1000000)
print("big", os.path.getsize("big"))
open("f", "w").close()
size(limit)
size(limit + 1)
size(1000)
size(limit + 1)
os.truncate("f", 0)
# a limit the program sets itself
resource.setrlimit(resource.RLIMIT_FSIZE, (3000, limit))
size(3001)
size(3000)
size(2999)
