# SPDX-License-Identifier: MIT
import sqlite3

c = sqlite3.Connection.__new__(sqlite3.Connection)
for method in (c.cursor, c.close):
    try:
        method()
    except sqlite3.ProgrammingError as e:
        print(e)
c.__init__(':memory:')
c.close()
c.close()
try:
    c.cursor()
except sqlite3.ProgrammingError as e:
    print(e)
