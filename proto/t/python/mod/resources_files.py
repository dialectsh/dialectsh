# SPDX-License-Identifier: MIT
import sys
from importlib.resources import files, as_file
from tempfile import TemporaryDirectory
from pathlib import Path
with TemporaryDirectory() as root:
    p = Path(root) / "resourcepkg"
    p.mkdir()
    (p / "__init__.py").write_text("")
    (p / "data.txt").write_text("café")
    sys.path.insert(0,root)
    with as_file(files("resourcepkg").joinpath("data.txt")) as f:
        print(f.read_text(), f.name)
