# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
try:
    print(c.execute('select "?" from (select ?)', (b'abc',)).fetchone())
except Exception as e:
    print(type(e).__name__)
print(c.execute('with q as (select :x, :y) select ":y", ":x" from q',
                {'x': b'\xff', 'y': b'\0'}).fetchone())
