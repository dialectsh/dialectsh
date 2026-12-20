# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
c.row_factory = sqlite3.Row
r = c.execute('select 1 as "éA", 2 as "éa"').fetchone()
print(r['éa'])
