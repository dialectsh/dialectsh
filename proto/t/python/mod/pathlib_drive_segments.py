# SPDX-License-Identifier: MIT
from pathlib import PureWindowsPath as W
for s in ('./x:y', '//?/UNC/team/files','//./c:', '//team/files', '//', 'c:foo'):
    p = W(s)
    print(str(p), p.drive, p.root, p.is_absolute())
print(W('d:/src') / W('./x:y'))
print(W('d:/src').with_name("x:y"))
print(W('a').with_name('x:y'))
print(W('c:/main.py').match('*:/*.py'))
print(W('İ') == W('i\u0307'))
print(W("//").joinpath("server").joinpath("share"))
