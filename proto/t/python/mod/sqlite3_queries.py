# SPDX-License-Identifier: MIT
import sqlite3 as s

c = s.connect(":memory:")
print(s.apilevel, s.paramstyle, c.autocommit, repr(c.isolation_level), c.in_transaction)
u = c.cursor()
print(u.description, u.lastrowid, u.rowcount, u.arraysize, u.connection is c)
u.execute("create table t(id integer primary key, v unique, data blob)")
print(c.in_transaction, u.rowcount, u.lastrowid)
u.execute("insert into t(v,data) values (?,?)", (9223372036854775807, b'\x00\xff'))
print(c.in_transaction, u.rowcount, u.lastrowid)
c.execute("create table temp1(x)")
print(c.in_transaction)
c.commit()
u.executemany("insert into t(v,data) values (:v,:d)", [
    {"v": 2.5, "d": None}, {"v": "café", "d": b""}])
print(u.rowcount, u.lastrowid, c.total_changes)
u.execute("select *, typeof(data) as kind from t order by id")
print(u.description, u.rowcount)
u.arraysize = 2
print(u.fetchmany(), u.fetchone(), u.fetchone(), u.fetchall())
c.row_factory = s.Row
r = c.execute("select id, v as Val from t order by id").fetchone()
print(r.keys(), r[0], r[-1], r["val"], len(r), tuple(r), dict(r))
print([r["id"] for r in c.execute("select id from t order by id")])
c.rollback()
print(c.in_transaction, c.total_changes, list(u.execute("select v from t")))
c.row_factory = lambda cur, r: dict(zip([x[0] for x in cur.description], r))
print(c.execute("select :x as a, :x as b, '?' as q", {"x": False}).fetchall())
c.row_factory = None
with c:
    c.execute("insert into t(v) values ('ok')")
try:
    with c:
        c.execute("insert into t(v) values ('lost')")
        c.execute("insert into t(v) values ('ok')")
except s.IntegrityError as e:
    print(isinstance(e, s.DatabaseError), str(e))
print(c.in_transaction, c.execute("select v from t order by id").fetchall())
c.execute("delete from t")
c.executescript("insert into t(v) values (1); insert into t(v) values (2);")
print(c.in_transaction, c.execute("select count(*) from t").fetchone())
c.isolation_level = None
u.execute("update t set v=v+10 returning v")
print(u.rowcount, u.fetchall(), u.rowcount, c.in_transaction)
for sql, params in [("select ?", ()), ("select :v", {}), ("select ?", {}),
                    ("select ?", ([],)), ("select * from missing", ()), ("select 1; select 2", ())]:
    try:
        c.execute(sql, params)
    except s.Error as e:
        print(type(e).__name__, str(e))
u.close()
try:
    u.fetchone()
except s.ProgrammingError as e:
    print(str(e))
c.close()
try:
    c.cursor()
except s.ProgrammingError as e:
    print(str(e))

c = s.connect(":memory:")
c.executescript("create table a(x, y); create index ax on a(x);")
c.execute("insert into a values(?, ?)", ("it's", s.Binary(b"\xfe")))
print(list(c.iterdump()))
u = c.execute("select ?, typeof(?), ?1", (b"\x00", b"a"))
print(u.description, u.fetchone())
c.close()
