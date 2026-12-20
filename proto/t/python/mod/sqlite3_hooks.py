# SPDX-License-Identifier: MIT
import sqlite3
cx = sqlite3.connect(":memory:")
cx.execute("create table t(a, secret)")
cx.execute("insert into t values ('b', 1), ('a', 2), ('C', 3)")
cx.create_collation("nocase", lambda a, b: (a.lower() > b.lower()) - (a.lower() < b.lower()))
cx.create_collation("rev", lambda a, b: (a < b) - (a > b))
print(cx.execute("select a from t order by a collate nocase").fetchall())
print(cx.execute("select a from t order by a collate rev").fetchall())
def bad(a, b):
    raise ValueError("collation failed")
cx.create_collation("bad", bad)
try:
    cx.execute("select a from t order by a collate bad").fetchall()
except Exception as e:
    print(type(e).__name__, e)
cx.create_collation("nint", lambda a, b: "x")
print(len(cx.execute("select a from t order by a collate nint").fetchall()))
cx.create_collation("rev", None)
try:
    cx.execute("select a from t order by a collate rev")
except sqlite3.OperationalError as e:
    print(e)
try:
    cx.create_collation("x", 1)
except TypeError as e:
    print(e)
seen = []
def auth(action, a, b, db, trigger):
    seen.append((action, a, b, db, trigger))
    if b == "secret":
        return sqlite3.SQLITE_DENY
    if b == "a" and action == sqlite3.SQLITE_READ:
        return sqlite3.SQLITE_IGNORE
    return sqlite3.SQLITE_OK
cx.set_authorizer(auth)
print(cx.execute("select a from t").fetchall())
print(sorted(set(seen)))
try:
    cx.execute("select secret from t")
except sqlite3.DatabaseError as e:
    print(type(e).__name__, e)
cx.set_authorizer(lambda *a: 1 / 0)
try:
    cx.execute("select 1")
except sqlite3.DatabaseError as e:
    print(type(e).__name__, e)
cx.set_authorizer(None)
print(cx.execute("select count(secret) from t").fetchone())
calls = []
cx.set_progress_handler(lambda: calls.append(1), 1)
cx.execute("select count(*) from t").fetchall()
print(len(calls) > 0)
cx.set_progress_handler(lambda: 1, 1)
try:
    cx.execute("select count(*) from t").fetchall()
except sqlite3.OperationalError as e:
    print(e)
def perr():
    raise ValueError
cx.set_progress_handler(perr, 1)
try:
    cx.execute("select count(*) from t").fetchall()
except sqlite3.OperationalError as e:
    print(e)
cx.set_progress_handler(None, 1)
print(cx.execute("select count(*) from t").fetchone())
import sys
errors = []
sys.unraisablehook = lambda event: errors.append((event.exc_type.__name__, event.object.__name__))
def broken_trace(sql):
    raise ValueError(sql)
cx.set_trace_callback(broken_trace)
sqlite3.enable_callback_tracebacks(True)
print(cx.execute("select 42").fetchone())
sqlite3.enable_callback_tracebacks(False)
cx.execute("select 43")
print(errors)
log = []
cx.set_trace_callback(log.append)
cx.executescript("select 1; select 2;")
cx.execute("select ?", (3,))
cx.set_trace_callback(None)
cx.execute("select 4")
print(log)
