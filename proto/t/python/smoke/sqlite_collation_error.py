# SPDX-License-Identifier: MIT
# A collation that raises an exception: SQLite cannot be told and goes on comparing. The statement must fail, change
# nothing, leave an open transaction as it was, and end soon.
import signal
import sqlite3
import time

ROWS = 25
KEY = "'o00020x'"
STATEMENTS = {
    "delete": f"delete from t where a={KEY}",
    "update": f"update t set b=-1 where a={KEY}",
    "update key": f"update or replace t set a={KEY} where b=5",
    "replace": f"insert or replace into t values({KEY},-1)",
    "ignore": f"insert or ignore into t values({KEY},-1)",
    "upsert": f"insert into t values({KEY},-1) on conflict(a) do update set b=-2",
    "several": f"insert or replace into t values({KEY},-1),('o00021x',-1)",
    "returning": f"delete from t where a={KEY} returning b",
    "trigger": f"insert into u values({KEY})",
    "create index": "create unique index i on t(a)",
    "create table": "create table v as select a, b from t order by b || a collate k",
    "reindex": "reindex",
    "vacuum": "vacuum",
    "copy": "insert into w select a, b from t",
}


class Fault:
    """The reverse order; raises an exception at its comparison number at, once it is switched on."""

    def __init__(self):
        self.at = self.count = 0

    def __call__(self, a, b):
        if self.at:
            self.count += 1
            if self.count == self.at:
                raise ValueError("boom")
        return (a < b) - (a > b)


def content(c):
    tables = [name for name, in c.execute("select name from sqlite_schema where type='table' order by name").fetchall()]
    return ([sorted(c.execute(f"select * from {name} not indexed").fetchall()) for name in tables],
            c.execute("select name, sql from sqlite_schema order by name").fetchall())


def attempt(statement, mode, kind, at):
    """None when the statement made fewer comparisons than at, else what is wrong afterwards."""
    fault = Fault()
    c = sqlite3.connect(":memory:", isolation_level=None)
    c.create_collation("k", fault)
    c.executescript(f"""create table t(a text collate k primary key, b){kind}; create table w(a text collate k primary key, b){kind};
        create table u(a); create table log(x); create trigger r after insert on u begin delete from t where a=new.a; end;""")
    c.executemany("insert into t values(?,?)", [("o%05d" % i, i) for i in range(ROWS)])
    if mode == "transaction":
        c.executescript("begin; insert into log values('mine'); savepoint s; insert into log values('mine too')")
    if mode == "reader":
        reader = c.execute("select b from t not indexed")
        next(reader)
    before = content(c)
    fault.at = at
    try:
        c.execute(statement).fetchall()
        result = "no error"
    except ValueError:
        result = ""
    reached, fault.at = fault.count >= at, 0
    if not reached:
        return None
    wrong = [result] if result else []
    if content(c) != before:
        wrong.append("changed")
    if c.execute("pragma integrity_check").fetchall() != [("ok",)]:
        wrong.append("damaged")
    if c.in_transaction != (mode == "transaction"):
        wrong.append("transaction")
    if mode == "reader" and len(reader.fetchall()) != ROWS - 1:
        wrong.append("reader")
    if mode == "transaction":
        c.execute("release s")
        c.execute("commit")
        if c.execute("select count(*) from log").fetchone() != (2,):
            wrong.append("commit")
    c.close()
    return wrong


for name, statement in STATEMENTS.items():
    seen = 0
    for kind in "", " without rowid":
        for mode in "alone", "transaction", "reader":
            if name == "vacuum" and mode != "alone":
                continue
            at = 1
            while (wrong := attempt(statement, mode, kind, at)) is not None:
                seen += 1
                if wrong:
                    print(name, mode, kind, at, wrong)
                at += 1 if at < 5 else at
    print(name, "undone" if seen > 9 else f"only {seen} comparisons")

# a transaction that SQLite itself has rolled back, and an error of SQLite, read as they do without a collation
c = sqlite3.connect(":memory:")
c.create_collation("k", Fault())
c.execute("create table t(a unique, b check(b > 0))")
c.execute("insert into t values(1, 1)")
for statement in ("insert into t values(1, 1)", "insert into t values(2, 0)", "insert or rollback into t values(1, 1)"):
    try:
        c.execute(statement)
    except sqlite3.IntegrityError as e:
        print(e, c.in_transaction)
rows = c.execute("insert into t values(4, 4), (5, 5) returning a")
print(next(rows), rows.fetchall(), c.in_transaction)
c.commit()
c.close()


# an exception out of a signal handler while the collation runs: no later comparison runs the script again
def late(a, b):
    calls.append(a)
    while True:
        pass


def alarm(*args):
    raise TimeoutError("alarm")


calls = []
signal.signal(signal.SIGALRM, alarm)
c = sqlite3.connect(":memory:")
c.create_collation("late", late)
c.execute("create table t(a)")
c.executemany("insert into t values(?)", [(str(i),) for i in range(1000)])
signal.setitimer(signal.ITIMER_REAL, 0.2)
start = time.monotonic()
try:
    print(c.execute("select a from t order by a collate late").fetchall())
except TimeoutError as e:
    print(e, len(calls), time.monotonic() - start < 5)
