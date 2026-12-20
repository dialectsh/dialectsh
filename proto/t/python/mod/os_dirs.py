# SPDX-License-Identifier: MIT
import os
base = "walk-" + str(os.getpid())
os.mkdir(base)
os.mkdir(base + "/a")
os.symlink("a",base + "/b")
try:
    print(sorted(os.listdir(base)))
    with os.scandir(base) as it:
        for e in sorted(it, key=lambda x:x.name):
            print(e.name, e.is_dir(), e.is_symlink(), e.stat().st_ino == os.stat(e.path).st_ino)
    print([x[0] == base for x in os.walk(base,topdown=False)])
    for root,dirs,files in os.walk(base):
        print(sorted(dirs), files)
        dirs.clear()
finally:
    os.unlink(base + "/b")
    os.rmdir(base + "/a")
    os.rmdir(base)
