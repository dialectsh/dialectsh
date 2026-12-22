# SPDX-License-Identifier: MIT
import sqlite3

c = sqlite3.connect(':memory:')
try:
    c.cursor(lambda db: None)
except TypeError as exc:
    print(exc)
cur = c.cursor()
def recursive(value):
    try:
        cur.__init__(c)
    except sqlite3.ProgrammingError as e:
        print(e)
    return value
c.create_function('echo', 1, recursive)
print(cur.execute('select echo(42)').fetchone())
c.close()
