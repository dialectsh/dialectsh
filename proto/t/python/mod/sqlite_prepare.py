# SPDX-License-Identifier: MIT
import inspect, sqlite3
c = sqlite3.connect(':memory:')
print(inspect.signature(c))
s = c("create table sample(a)")
print(type(s).__name__, c.execute("select count(*) from sqlite_master").fetchone())
for cls in (type(s), sqlite3.Blob):
    try:
        cls()
    except TypeError:
        print(cls.__name__)
c.close()
