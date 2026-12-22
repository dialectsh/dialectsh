# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
try:
    sqlite3.Row(c.cursor(), ())['absent']
except IndexError as exc:
    print(exc)
try:
    c.execute("select cast(x'61ff62' as text) as t").fetchone()
except sqlite3.OperationalError as exc:
    print(exc)
c.close()
