# SPDX-License-Identifier: MIT
import pathlib, posixpath
from pathlib._abc import PurePathBase
class Item(PurePathBase):
    parser = posixpath
p = Item('docs', 'story.md')
print(p.stem, p.suffix, p.parts)
print(pathlib.Path('/a b').as_uri())
