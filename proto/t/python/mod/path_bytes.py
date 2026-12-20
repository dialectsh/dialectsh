# SPDX-License-Identifier: MIT
from pathlib import PureWindowsPath, PurePosixPath
for cls in (PureWindowsPath, PurePosixPath):
    p = cls('a/b')
    print(repr(p), bytes(p))
    try:
        cls(b'abc')
    except TypeError as e:
        print(e)
