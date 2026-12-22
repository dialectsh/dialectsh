# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(':memory:')
c.execute('create table t(a)')
c.execute('insert into t values(zeroblob(4))')
try:
    c.blobopen('t', 'a', 1, name='missing')
except sqlite3.Error as exc:
    print(exc)
with c.blobopen('t', 'a', 1) as b:
    for key, value in [(0, 2**65), (-5, 1), (2, 255)]:
        try:
            b[key] = value
        except (ValueError, IndexError) as exc:
            print(exc)
    print(b.read())
c.close()
