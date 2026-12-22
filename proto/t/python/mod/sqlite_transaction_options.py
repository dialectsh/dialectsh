# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
for name in ('isolation_level', 'autocommit'):
    try:
        delattr(c, name)
    except AttributeError as exc:
        print(exc, repr(getattr(c, name)))
c.close()
