# SPDX-License-Identifier: MIT
import sqlite3
import datetime
import tempfile
import os
import warnings

warnings.simplefilter("ignore", DeprecationWarning)

class Thing:
    def __init__(self, value):
        self.value = value

sqlite3.register_adapter(Thing, lambda t: t.value)
sqlite3.register_converter("thing", lambda b: b.decode().upper())
with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "example.db")
    c = sqlite3.connect(path, detect_types=3, isolation_level="immediate")
    print(c.isolation_level)
    c.execute("create table t(a date, b timestamp, c THING)")
    c.execute("insert into t values(?,?,?)", (
        datetime.date(2024, 2, 29), datetime.datetime(2025, 1, 2, 3, 4, 5, 600), Thing("abc")))
    print(c.execute("select * from t").fetchone())
    cur = c.execute('select c as "value [thing]" from t')
    print(cur.description[0][0], cur.fetchone())
    c.isolation_level = None
    print(c.in_transaction)
    c.close()
    c = sqlite3.connect("file:" + path + "?mode=ro", uri=[1])
    c.text_factory = bytes
    print(c.execute("select * from t").fetchall())
    try:
        c.execute("delete from t")
    except sqlite3.OperationalError as e:
        print(str(e))
    c.close()
c = sqlite3.connect(":memory:", autocommit=False)
print(c.in_transaction)
c.commit()
print(c.in_transaction)
c.autocommit = True
print(c.in_transaction)
c.close()

with tempfile.TemporaryDirectory() as d:
    path = os.path.join(d, "invalid.db")
    for options in ({"autocommit": 1}, {"isolation_level": "bad"},
                    {"detect_types": "bad"}, {"unexpected": True}):
        try:
            sqlite3.connect(path, **options)
        except (ValueError, TypeError) as e:
            print(type(e).__name__, os.path.exists(path))
    c = sqlite3.connect(path, uri=[])
    c.execute("create table a(x)")
    for f in (c.execute, c.cursor().execute):
        try:
            f(sql="insert into a values (1)")
        except TypeError as e:
            print(str(e))
    print(c.total_changes)
    c.close()
