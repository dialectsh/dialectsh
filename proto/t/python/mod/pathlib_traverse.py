# SPDX-License-Identifier: MIT
from pathlib import Path
from pathlib._abc import PathBase
import posixpath

class Tree(PathBase):
    parser = posixpath
    def iterdir(self):
        for name in {'root': ['a', 'b'], 'a': ['leaf']}.get(posixpath.basename(str(self).rstrip("/")), []):
            yield self / name
    def is_dir(self, *, follow_symlinks=True):
        return self.name in ('root', 'a')

root = Tree('root')
print(sorted(str(x) for x in root.rglob('*')))
for path, dirs, files in root.walk():
    print(str(path), dirs, files)
    dirs.clear()
for pattern in ('', '.', './'):
    try:
        list(Path().glob(pattern))
    except ValueError as exc:
        print(exc)
