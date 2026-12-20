# SPDX-License-Identifier: MIT
import os, glob
root = "glob_test_" + str(os.getpid())
os.makedirs(root + "/sub")
try:
    for name in ["a.txt", ".dot", "sub/b.txt"]:
        open(root + "/" + name, "w").close()
    print(sorted(glob.glob("**/*.txt", recursive=True, root_dir=root)))
    print(sorted(glob.iglob("**", root_dir=root, recursive=True, include_hidden=True)))
    print(glob.escape("a[1]*?"))
finally:
    for name in ["a.txt", ".dot", "sub/b.txt"]:
        os.unlink(root + "/" + name)
    os.rmdir(root + "/sub")
    os.rmdir(root)
