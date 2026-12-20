# SPDX-License-Identifier: MIT
import errno
import posixpath
from pathlib._abc import PathBase

class Link(PathBase):
    parser = posixpath
    def readlink(self):
        if self.name == "alias":
            return type(self)("../target")
        raise OSError(errno.EINVAL, "ordinary directory")
    def stat(self, *, follow_symlinks=True):
        class Stat:
            st_mode = 0o120000 if self.name == "alias" else 0o040000
            st_dev = 1
            st_ino = 2 if follow_symlinks else 3
        return Stat()

p = Link("/srv/alias")
print(p.resolve(strict=True))
print(p.lstat().st_ino, p.samefile("/target"))
