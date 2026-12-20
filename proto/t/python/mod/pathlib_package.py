# SPDX-License-Identifier: MIT
import os, posixpath
from pathlib._local import Path
from pathlib._abc import PurePathBase
print(Path.parser is posixpath, Path('a') / 'b')
print(posixpath.splitroot(b'///a'), posixpath.splitdrive('a'), posixpath.ismount('/'))
print(os.get_exec_path({'PATH':'a::b'}), isinstance(os.getcwdb(), bytes))
