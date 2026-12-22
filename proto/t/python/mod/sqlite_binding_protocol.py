# SPDX-License-Identifier: MIT
import sqlite3

class Keys(dict):
    def __missing__(self, key):
        return key.upper()

class Params:
    def __len__(self):
        return 2
    def __getitem__(self, index):
        print('read', index)
        return index + 10

db = sqlite3.connect(':memory:')
print(db.execute('select :name', Keys()).fetchone())
print(db.execute('select ?, ?', Params()).fetchone())
try:
    db.execute('select ?', Params())
except sqlite3.ProgrammingError:
    print('wrong count')
db.close()
