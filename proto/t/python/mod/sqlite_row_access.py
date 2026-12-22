# SPDX-License-Identifier: MIT
import sqlite3

class Level(str):
    pass

db = sqlite3.connect(':memory:', isolation_level=Level('immediate'))
db.row_factory = sqlite3.Row
c = db.cursor()
print(db.isolation_level, c.setinputsizes([10]), c.setoutputsize(40, 0))
a, b = c.execute('select 1 as n union all select 1')
print(a == b, hash(a) == hash(b), a[:], a['N'])
try:
    a[0.0]
except IndexError as e:
    print(e)
db.close()
