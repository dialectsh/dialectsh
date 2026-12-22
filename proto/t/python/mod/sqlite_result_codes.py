# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
c.execute('create table t(a not null check(a>2))')
for value in (1, None):
    try:
        c.execute('insert into t values(?)', (value,))
    except sqlite3.IntegrityError as exc:
        print(exc.sqlite_errorcode, exc.sqlite_errorname)
c.close()
