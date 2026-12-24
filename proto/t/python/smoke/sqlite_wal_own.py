# SPDX-License-Identifier: MIT
# A database in WAL mode belongs to one connection at a time: connections that the script dropped let go of it, the
# mode may change under an open connection, and what the module does for that is not shown to the script's callbacks.
import gc
import os
import sqlite3
import tempfile
import time


def to_wal(path):
    other = sqlite3.connect(path)
    other.execute("pragma locking_mode=exclusive")
    other.execute("pragma journal_mode=wal")
    other.close()


def add(path, value):
    c = sqlite3.connect(path, timeout=30)
    c.execute("insert into t values (?)", (value,))
    c.commit()


class Store:
    def __init__(self):
        self.c = sqlite3.connect(":memory:")

    def __del__(self):
        for use in (lambda: self.c.execute("select 1"), self.c.commit, self.c.cursor):
            try:
                use()
                print("open")
            except sqlite3.ProgrammingError as e:
                print(e)
        self.c.close()


with tempfile.TemporaryDirectory() as directory:
    path = os.path.join(directory, "x.db")
    c = sqlite3.connect(path)
    c.execute("create table t(a)")
    c.commit()

    # the file is put in WAL mode while c is open: first between two statements, then between c's look at the mode and
    # its statement, which the authorizer makes possible
    actions, traced = [], []
    c.set_authorizer(lambda *action: actions.append(action[:3]) or sqlite3.SQLITE_OK)
    c.set_trace_callback(traced.append)
    to_wal(path)
    print(c.execute("select count(*) from t").fetchall(), sorted(set(actions), key=str), traced)
    c.close()

    path = os.path.join(directory, "y.db")
    c = sqlite3.connect(path)
    c.execute("create table t(a)")
    c.commit()
    selects = []

    def late(action, *rest):
        if action == sqlite3.SQLITE_SELECT:
            selects.append(action)
            if len(selects) == 2:
                to_wal(path)
        return sqlite3.SQLITE_OK

    c.set_authorizer(late)
    print(c.execute("select count(*) from t").fetchall(), len(selects) >= 2)
    c.close()

    start = time.monotonic()
    for value in range(5):
        add(path, value)
    with sqlite3.connect(path, timeout=30) as c:
        c.execute("insert into t values (5)")
    with sqlite3.connect(path, timeout=30) as c:
        print(c.execute("select count(*) from t").fetchall())
    c.close()
    print(time.monotonic() - start < 15 or "waited for its own connections")

    # a copy out of a database, and into one, that a dropped connection still holds
    start = time.monotonic()
    memory = sqlite3.connect(":memory:")
    add(path, 6)
    sqlite3.connect(path).backup(memory)
    print(memory.execute("select count(*) from t").fetchall())
    add(path, 7)
    memory.backup(sqlite3.connect(path))
    gc.collect()
    print(time.monotonic() - start < 15 or "waited for its own connections")
    # one that somebody still uses is not waited for without an end: the lock lasts as long as its connection
    holder = sqlite3.connect(path)
    print(holder.execute("select count(*) from t").fetchall())
    late = sqlite3.connect(path, timeout=0.05)
    for source, target in ((late, memory), (memory, late)):
        try:
            source.backup(target, sleep=0.01)
        except sqlite3.OperationalError as e:
            print(str(e).split(" (")[0], "WAL mode" in str(e))
    # nor is a transaction of the source itself, which could never end meanwhile
    memory.execute("insert into t values (8)")
    try:
        memory.backup(sqlite3.connect(":memory:"))
    except sqlite3.OperationalError as e:
        print(e)
    memory.rollback()

    # a database that leaves WAL mode is shared again, whoever changed it
    print(holder.execute("pragma journal_mode=delete").fetchall())
    late.execute("insert into t values (9)")
    late.commit()
    print(holder.execute("select count(*) from t").fetchall(), holder.execute("pragma locking_mode").fetchall())
    holder.close()
    to_wal(path)
    waiting = sqlite3.connect(path, timeout=0.05)
    print(late.execute("select count(*) from t").fetchall(), late.execute("pragma journal_mode=delete").fetchall())
    waiting.execute("insert into t values (10)")
    waiting.commit()
    print(late.execute("select count(*) from t").fetchall())

store = Store()
del store
gc.collect()
