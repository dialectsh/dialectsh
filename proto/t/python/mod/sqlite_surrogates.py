# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
for operation in (c.execute, c.executescript, lambda x: c.create_collation(x, None)):
    try:
        operation("select '\udcff'")
    except UnicodeEncodeError as exc:
        print(exc.start, exc.end)
c.close()
