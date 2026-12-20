# SPDX-License-Identifier: MIT
import os, stat
base = "dsh-b1-" + str(os.getpid())
os.makedirs(base + "/a/b")
os.makedirs(base + "/a/b", exist_ok=True)
os.chdir(base)
try:
    with open("f","w") as f:
        f.write("abc")
    os.chmod("f", 0o600)
    os.utime("f", (100, 200))
    os.symlink("f","l")
    s = os.stat("l")
    print(s.st_size, stat.S_IMODE(s[0]), s.st_atime, s.st_mtime, os.access("l",os.R_OK))
    print(os.readlink("l"),stat.S_ISLNK(os.lstat("l").st_mode),len(s))
    os.rename("l","m")
    os.unlink("m")
    os.remove("f")
    try:
        os.stat("f")
    except FileNotFoundError as e:
        print(e.errno, e.filename, e.strerror == os.strerror(e.errno))
finally:
    os.removedirs("a/b")
    os.chdir("..")
    os.rmdir(base)
