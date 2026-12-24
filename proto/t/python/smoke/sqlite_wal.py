# SPDX-License-Identifier: MIT
# Databases in WAL mode: opened alone, with the exclusive lock, and never while somebody else has them open.
import os
import sqlite3
import subprocess
import sys
import tempfile


def attempt(connection, query):
    try:
        return connection.execute(query).fetchall()
    except sqlite3.OperationalError as e:
        return str(e).split(" (")[0], "WAL mode" in str(e), e.sqlite_errorname


with tempfile.TemporaryDirectory() as directory:
    path = os.path.join(directory, "x.db")
    first = sqlite3.connect(path)
    first.execute("pragma locking_mode=exclusive")
    print(first.execute("pragma journal_mode=wal").fetchall())
    first.execute("create table t(a)")
    first.execute("insert into t values (1)")
    first.commit()
    other = sqlite3.connect(path, timeout=0.05)
    print(attempt(other, "select * from t"))
    first.close()

    # the connection sees the mode by itself, and the script's callbacks see no statement of ours
    traced = []
    other.set_trace_callback(traced.append)
    print(attempt(other, "select * from t"), attempt(other, "pragma journal_mode"), traced)
    other.close()
    print(os.listdir(directory))
    print(attempt(sqlite3.connect(f"file:{path}?mode=ro", uri=True), "select * from t"))

    # a connection left open is closed at the end of the script, which writes the log back into the database
    script = "import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute('insert into t values (2)'); c.commit()"
    subprocess.run([sys.executable, "-c", script, path], check=True)
    print(os.listdir(directory))
    c = sqlite3.connect(path)
    print(c.execute("select * from t").fetchall(), c.execute("vacuum").fetchall())
    c.close()

    # A reader holds the shared lock, as every connection to a database in WAL mode does while it is open.
    plain = os.path.join(directory, "y.db")
    reader = sqlite3.connect(plain, isolation_level=None)
    reader.execute("create table t(a)")
    reader.execute("begin")
    reader.execute("select * from t").fetchall()
    with open(plain, "r+b") as f:
        f.seek(18)
        f.write(b"\2\2")
    with open(plain, "rb") as f:
        before = f.read()
    writer = sqlite3.connect(plain, timeout=0.05)
    print(attempt(writer, "insert into t values (1)"))
    with open(plain, "rb") as f:
        print(f.read() == before, os.listdir(directory).count("y.db-wal"))
    reader.execute("rollback")
    print(attempt(writer, "insert into t values (1)"), attempt(writer, "select * from t"))
    writer.close()
