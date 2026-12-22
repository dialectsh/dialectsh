# SPDX-License-Identifier: MIT
# os.link, os.mkfifo, os.mknod, device numbers and ownership calls.
import os, stat, tempfile
with tempfile.TemporaryDirectory() as d:
    a = os.path.join(d, "a")
    with open(a, "w") as f:
        f.write("x")
    os.link(a, os.path.join(d, "b"))
    print(os.stat(a).st_nlink, os.path.samefile(a, os.path.join(d, "b")))
    try:
        os.link(a, os.path.join(d, "b"))
    except FileExistsError as exc:
        print(type(exc).__name__, exc.errno, os.path.basename(exc.filename), os.path.basename(exc.filename2))
    os.mkfifo(os.path.join(d, "fifo"), 0o600)
    print(stat.S_ISFIFO(os.stat(os.path.join(d, "fifo")).st_mode))
    os.mknod(os.path.join(d, "plain"))
    print(stat.S_ISREG(os.stat(os.path.join(d, "plain")).st_mode))
    dev = os.makedev(259, 70000)
    print(dev, os.major(dev), os.minor(dev), os.makedev(8, 1))
    os.symlink("a", os.path.join(d, "s"))
    os.lchown(os.path.join(d, "s"), -1, -1)
    for name, options in (("s1", {}), ("s2", {"follow_symlinks": False})):
        os.link(os.path.join(d, "s"), os.path.join(d, name), **options)
        print(os.readlink(os.path.join(d, name)))
    os.chown(a, os.getuid(), -1)
    os.chown(os.path.join(d, "s"), -1, -1, follow_symlinks=False)
    print(os.stat(a).st_uid == os.getuid())
    print(os.path.realpath(os.path.join(d, "missing", "x"), strict=os.path.ALLOW_MISSING) == os.path.join(d, "missing", "x"))
    try:
        os.path.realpath(os.path.join(d, "a", "x"), strict=os.path.ALLOW_MISSING)
    except NotADirectoryError as exc:
        print(type(exc).__name__, exc.errno)
