# SPDX-License-Identifier: MIT
from pathlib._abc import PurePathBase
from pathlib import PurePath, UnsupportedOperation

class Virtual(PurePathBase):
    parser = PurePath.parser

for text in ("", ".", "a/b/.", "a/b/"):
    p = Virtual(text)
    print(p.parts, repr(p.stem), repr(str(p.with_name(""))))
try:
    print(PurePathBase("x").drive)
except UnsupportedOperation:
    print("parser unavailable")
