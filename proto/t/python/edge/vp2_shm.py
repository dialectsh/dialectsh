# SPDX-License-Identifier: MIT
import _posixshmem as shm
import os

name = "/dialectsh-" + str(os.getpid())
fd = shm.shm_open(name, os.O_CREAT | os.O_EXCL | os.O_RDWR, 0o600)
try:
    try:
        shm.shm_open(name, os.O_CREAT | os.O_EXCL | os.O_RDWR)
    except FileExistsError as exc:
        print(exc.filename == name)
    os.write(fd, b"value")
    reader = shm.shm_open(name, os.O_RDONLY)
    try:
        print(os.read(reader, 5))
    finally:
        os.close(reader)
finally:
    os.close(fd)
    shm.shm_unlink(name)
for path in ("", "a/b", "/../item"):
    try:
        shm.shm_open(path, os.O_RDONLY)
    except OSError as exc:
        print(exc.errno, exc.filename == path)
