# SPDX-License-Identifier: MIT
from pathlib import Path, PurePosixPath, PureWindowsPath
print(PurePosixPath._parse_path("//dir/./name"))
print(PurePosixPath(PureWindowsPath("C:/tmp/file")))
class Local(Path):
    pass
print(type(Local.cwd()).__name__)
for uri in ("file:///a%20b", "file:///alpha", "file:////alpha/b"):
    print(Local.from_uri(uri))
