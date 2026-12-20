# SPDX-License-Identifier: MIT
from pathlib import PureWindowsPath as W, PurePosixPath as U
for p in (W('C:/A', 'b.txt'), W('//host/share/dir'), W('D:foo'), W('/abc')):
    print(p, p.parts, p.drive, p.root, p.parent, p.is_absolute(), p.as_posix())
    if p.is_absolute():
        print(p.as_uri())
print(W('A') == W('a'), W('a') == U('a'), W('c:/A/B').relative_to('C:/a'))
print(W('X.py').match('*.PY'))
