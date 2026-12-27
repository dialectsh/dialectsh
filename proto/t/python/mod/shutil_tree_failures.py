# SPDX-License-Identifier: MIT
# What copytree cannot copy stops nothing else: the failures of the whole tree come together, at the end
import os, shutil, tempfile
from unittest.mock import patch

def show(top):
    found = []
    for path, dirs, files in os.walk(top):
        for name in dirs + files:
            full = os.path.join(path, name)
            found.append(full + (" -> " + os.readlink(full) if os.path.islink(full) else ""))
    print(sorted(found))

def attempt(name, *args, **kw):
    try:
        print(name, shutil.copytree(*args, **kw))
    except shutil.Error as e:
        print(name, len(e.args), len(e.args[0]))
        for item in sorted(e.args[0]):
            print("  ", item)
    show(args[1])

home = os.getcwd()
with tempfile.TemporaryDirectory() as root:
    os.chdir(root)
    os.makedirs("d/sub/deep")
    for name in ("d/a", "d/m", "d/z", "d/sub/a", "d/sub/z", "d/sub/deep/z"):
        with open(name, "w") as f:
            f.write(name)
    for name in ("d/fifo", "d/sub/fifo", "d/sub/deep/fifo"):
        os.mkfifo(name)
    os.symlink("nowhere", "d/dangling")
    os.symlink("a", "d/link")
    attempt("plain", "d", "e1")
    attempt("symlinks", "d", "e2", symlinks=True)
    # (CPython looks for the target of d/link in the current directory and leaves the link out as well)
    attempt("dangling", "d", "e3", ignore=shutil.ignore_patterns("link"), ignore_dangling_symlinks=True)
    attempt("ignored", "d", "e4", ignore=shutil.ignore_patterns("fifo", "dang*"))
    attempt("there already", "d", "e2", symlinks=True, dirs_exist_ok=True)
    os.mkdir("e5")
    with open("e5/sub", "w") as f:
        f.write("a file")
    attempt("file for a directory", "d", "e5", ignore=shutil.ignore_patterns("fifo", "dang*"), dirs_exist_ok=True)
    def refuse(src, dst):
        if src.endswith("a"):
            raise OSError("refused " + src)
        return shutil.copyfile(src, dst)
    attempt("function", "d/sub", "e6", copy_function=refuse)
    def nostat(src, dst, **kw):
        raise OSError(1, "no metadata", dst)
    with patch.object(shutil, "copystat", nostat):
        attempt("copystat", "d/sub", "e7", copy_function=shutil.copyfile)
    def wrong(src, dst):
        raise ValueError("not about files")
    try:
        shutil.copytree("d", "e8", copy_function=wrong)
    except ValueError as e:
        print(type(e).__name__, e)
    with patch.object(os, "rename", side_effect=OSError(18, "cross-device")):
        try:
            shutil.move("d", "moved")
        except shutil.Error as e:
            print("move", len(e.args[0]), os.path.exists("d/a"), os.path.exists("moved/z"))
    os.chdir(home)
