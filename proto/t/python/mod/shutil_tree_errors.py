# SPDX-License-Identifier: MIT
import os, shutil, tempfile
with tempfile.TemporaryDirectory() as root:
    path = os.path.join(root, 'file')
    open(path, 'w').close()
    def report(fn, name, exc):
        print(fn.__name__, name == path, type(exc).__name__)
    shutil.rmtree(path, onexc=report)
    print(os.path.isfile(path))
    fd = os.open(root, os.O_RDONLY)
    try:
        os.mkdir(os.path.join(root, 'sub'))
        shutil.rmtree('sub', dir_fd=fd)
    finally:
        os.close(fd)
    print(os.listdir(root))
