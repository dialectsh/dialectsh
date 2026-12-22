# SPDX-License-Identifier: MIT
import pathlib
import os
from pathlib._abc import PathBase

p = PathBase("test")
print(hasattr(p, "__bytes__"), hasattr(p, "__fspath__"))
for f in (p.stat, p.as_uri, lambda: p.hardlink_to("other")):
    try:
        f()
    except pathlib.UnsupportedOperation:
        print("unsupported")
print(isinstance(pathlib.PurePath("a"), os.PathLike))
