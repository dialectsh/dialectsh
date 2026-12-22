# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
for category, limit, sql in [(sqlite3.SQLITE_LIMIT_SQL_LENGTH, 8, 'select 10'),
                             (sqlite3.SQLITE_LIMIT_VARIABLE_NUMBER, 1, 'select ?, ?')]:
    previous = c.setlimit(category, limit)
    print(c.getlimit(category), c.setlimit(category, -1))
    try:
        c.execute(sql)
    except sqlite3.Error as exc:
        print(type(exc).__name__, str(exc))
    print(c.setlimit(category, previous))
c.setlimit(sqlite3.SQLITE_LIMIT_LENGTH, 1000)
c.set_trace_callback(print)
c.execute("select ?", ("a" * 1000,))
c.set_trace_callback(None)
c.close()
