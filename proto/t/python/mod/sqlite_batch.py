# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:")
u = c.execute("select 42")
for n in (-1, -2**100, 2**32, 1.5):
    try:
        u.arraysize = n
    except Exception as e:
        print(type(e).__name__, u.arraysize)
try:
    del u.arraysize
except AttributeError:
    print(u.arraysize)
print(u.fetchmany(0), u.fetchall())
c.close()
