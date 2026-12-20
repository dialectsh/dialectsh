# SPDX-License-Identifier: MIT
from pathlib import PurePosixPath, PureWindowsPath
for base in (PurePosixPath, PureWindowsPath):
    class Tagged(base):
        def __init__(self, *args, tag):
            super().__init__(*args)
            self.tag = tag
        def with_segments(self, *args):
            return type(self)(*args, tag=self.tag)
    p = Tagged("a/b", tag=7)
    for child in (p.parent, p / "c", p.with_suffix(".txt"), p.relative_to("a")):
        print(child.tag, str(child))
