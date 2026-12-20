# SPDX-License-Identifier: MIT
import importlib
import sys

mod = importlib.import_module("_pkg.state")
assert mod is importlib.import_module(".state", package="_pkg")
assert mod is importlib.import_module(name="..state", package="_pkg.sub")
mod.keep = 17
print(mod.runs, importlib.reload(mod) is mod, mod.runs, mod.keep)
del sys.modules[mod.__name__]
try:
    importlib.reload(mod)
except ImportError as e:
    print(e.name, str(e))
try:
    importlib.import_module(".state")
except TypeError as e:
    print(e)

from importlib.resources import files, as_file

with as_file(files("_pkg").joinpath("child.py")) as path:
    assert path.is_file()
    assert "SPDX" in path.read_text(encoding="ascii")
    with open(path, encoding="ascii") as stream:
        assert stream.encoding == "ascii"
        assert stream.read(1) == "#"
