# SPDX-License-Identifier: MIT
import sqlite3
class Cursor(sqlite3.Cursor):
    def __init__(self, db):
        pass
db = sqlite3.connect(':memory:')
print(sqlite3.Row(db.cursor(), ()).keys())
try:
    Cursor(db).execute('select 1')
except sqlite3.ProgrammingError:
    print('uninitialized')
db.close()
