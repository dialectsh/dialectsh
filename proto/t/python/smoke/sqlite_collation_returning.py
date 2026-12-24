# SPDX-License-Identifier: MIT
# Statements with RETURNING that are read in part, on a connection with a collation: the rows left are read into memory
# before the next statement that writes, so that one can always be undone alone. And a transaction that is lost.
import os
import random
import signal
import sqlite3
import subprocess


class Order:
    def __init__(self):
        self.bad = False

    def __call__(self, a, b):
        if self.bad:
            raise ValueError("boom")
        return (a > b) - (a < b)


def connect(order=None):
    c = sqlite3.connect(":memory:", isolation_level=None)
    if order:
        c.create_collation("k", order)
    return c


def attempt(f, *args):
    try:
        return f(*args)
    except (sqlite3.Error, ValueError) as e:
        return f"{type(e).__name__}: {e}"


def names(c, table="o"):
    return [x for x, in c.execute(f"select x from {table}").fetchall()]


# the failing statement alone is undone, and the script's rollback takes back what comes after it
for end in "rollback", "commit":
    order = Order()
    c = connect(order)
    c.executescript("create table u(a text collate k primary key, b); insert into u values('x', 1); create table o(x)")
    c.execute("begin")
    c.execute("insert into o values('first')")
    rows = c.execute("insert into o values('second'), (x'00ff'), (null), (2.5), (7) returning x, typeof(x)")
    print(next(rows))
    order.bad = True
    print(attempt(c.execute, "update u set b=2 where a='x'"), c.in_transaction)
    order.bad = False
    print(rows.fetchall(), rows.rowcount)
    c.execute("insert into o values('later')")
    c.execute(end)
    print(end, names(c), c.execute("select b from u").fetchall())

# without a transaction the statement read in part commits when the next one writes
order = Order()
c = connect(order)
c.executescript("create table u(a text collate k primary key, b); insert into u values('x', 1); create table o(x)")
rows = c.execute("insert into o values('one'), ('two'), ('three') returning x")
next(rows)
order.bad = True
print(attempt(c.execute, "delete from u where a='x'"), c.in_transaction)
order.bad = False
print(rows.fetchall(), rows.rowcount, names(c), c.execute("select * from u").fetchall())
# one that fails at its end says so where its last row is read, and the statement that waited fails too
c.executescript("pragma foreign_keys=on; create table p(x primary key); create table f(x references p deferrable initially deferred)")
rows = c.execute("insert into f values(1), (2) returning x")
print(next(rows), attempt(c.execute, "insert into o values('four')"))
print(attempt(next, rows), names(c, "f"), names(c))

# a long statement is undone alone too, however much it still does after the failure
order = Order()
c = connect(order)
c.executescript("create table big(x); create table o(x)")
c.execute("insert into big with recursive r(i) as (select 1 union all select i+1 from r limit 150000) select i||'' from r")
c.execute("begin")
c.execute("insert into o values('mine')")
order.bad = True
print(attempt(c.execute, "insert into o select x from big where x||''='a' collate k or x>0"), c.in_transaction)
order.bad = False
print(names(c))


# random programs: the same tables as when each cursor is read to its end at once
def program(seed, whole):
    r = random.Random(seed)
    c = connect(Order())
    c.execute("create table u(a text unique, b)")
    c.execute("begin")
    cursors = [c.cursor() for _ in range(3)]
    for i in range(12):
        cursor, kind = r.choice(cursors), r.random()
        a = ["%s%d" % (r.choice("pq"), r.randrange(20)) for _ in range(3)]
        try:
            if kind < 0.45:
                cursor.execute("insert into u values(?,1),(?,2),(?,3) returning a", a)
                cursor.fetchall() if whole else cursor.fetchone()
            elif kind < 0.65:
                cursor.execute("insert into u values(?,4),(?,5),(?,6)", a)
            elif kind < 0.75:
                cursor.execute("update u set b=? where a>?", (i, a[0]))
            elif kind < 0.85:
                cursor.execute("rollback")
                c.execute("begin")
            else:
                cursor.fetchall()
        except sqlite3.IntegrityError:
            pass
    return c.execute("select * from u order by a").fetchall(), c.execute("pragma integrity_check").fetchall()


print("wrong", [seed for seed in range(200) if program(seed, False) != program(seed, True)])

# A signal interrupts a statement that writes, and SQLite undoes the whole transaction with it. Nothing the script
# still does in it is committed on its own.
signal.signal(signal.SIGTERM, lambda *args: None)
for order in None, Order():
    c = connect(order)
    c.execute("create table o(x)")
    # read ahead, and so committed, before the transaction begins; without a collation it is part of the transaction
    early = c.execute("insert into o values('early'), ('rows') returning x")
    next(early)
    c.execute("insert into o values('and more')")
    c.execute("begin")
    c.execute("insert into o values('mine')")
    rows = c.execute("insert into o values('one'), ('two') returning x")
    next(rows)
    kid = subprocess.Popen(["/bin/sh", "-c", f"while sleep 0.2; do kill -TERM {os.getpid()}; done"])
    # (it has no end)
    print(attempt(c.execute, "insert into o with recursive r(i) as (select 1 union all select i+1 from r) select i from r where i<0"))
    kid.kill()
    kid.wait()
    print(c.in_transaction, attempt(next, rows), attempt(next, early))
    for statement in "insert into o values('later')", "commit", "savepoint s", "rollback to s":
        print(attempt(c.execute, statement))
    print(names(c), c.in_transaction)
    c.rollback()
    print(c.in_transaction)
    c.execute("insert into o values('new')")
    print(names(c), c.in_transaction)

# A signal while rows are read ahead: the statement that waits fails, and each row is still given once
c = connect(Order())
c.executescript("create table t(a); create table o(x)")
ROWS = 200000
tries = 0
while True:
    c.execute("begin")
    rows = c.execute("insert into t with recursive r(i) as (select 1 union all select i+1 from r limit ?) select i from r returning a", (ROWS,))
    got = [next(rows)]
    kid = subprocess.Popen(["/bin/sh", "-c", f"while kill -TERM {os.getpid()}; do sleep 0.01; done"])
    result = attempt(c.execute, "insert into o values(1)")
    kid.kill()
    kid.wait()
    got += rows.fetchall()
    if [x for x, in got] != list(range(1, ROWS + 1)):
        print("wrong rows", len(got), len(set(got)))
        break
    c.rollback()
    tries += 1
    if isinstance(result, str) or tries == 200:
        print(result, "each row once")
        break
