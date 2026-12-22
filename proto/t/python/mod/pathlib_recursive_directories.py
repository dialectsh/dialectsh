# SPDX-License-Identifier: MIT
from pathlib import Path
from tempfile import TemporaryDirectory

with TemporaryDirectory() as loc:
    root = Path(loc)
    (root / "folder").mkdir()
    (root / "folder" / "sub").mkdir()
    (root / "folder" / "item").touch()
    for pat in ("*/*/**", "*/**/..", "*/*/**/.."):
        print(sorted(str(x.relative_to(root)) for x in root.glob(pat, recurse_symlinks=True)))
from pathlib._abc import PathBase
from pathlib import PurePath
class Node(PathBase):
    parser = PurePath.parser
    def stat(self, **kw): return None
    def iterdir(self):
        return iter(())
    def is_dir(self, **kw):
        return True

for pat in ("**", "**/", "**/**", ""):
    print(pat, list(map(str,Node("tree").glob(pat))), list(map(str,Node("tree").rglob(pat))))
