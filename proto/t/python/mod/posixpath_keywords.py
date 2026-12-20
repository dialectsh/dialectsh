# SPDX-License-Identifier: MIT
import posixpath as p
print(p.exists(path='.'), p.lexists(path=b'.'))
for f in (p.join, p.relpath):
    try:
        f('x', b'y')
    except TypeError as e:
        print(e)
