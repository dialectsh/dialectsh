# SPDX-License-Identifier: MIT
# VACUUM works; an authorizer of the script sees its ATTACH and may refuse it.
import os
import sqlite3
import tempfile

with tempfile.TemporaryDirectory() as directory:
    for name in (os.path.join(directory, "x.db"), ":memory:"):
        c = sqlite3.connect(name)
        c.execute("create table t(a)")
        c.executemany("insert into t values (?)", [("x" * 1000,)] * 500)
        c.commit()
        c.execute("delete from t where rowid > 2")
        try:
            c.execute("vacuum")
        except sqlite3.OperationalError as e:
            print(e)
        c.commit()
        actions = []
        c.set_authorizer(lambda action, *rest: actions.append((action, rest[0])) or 0)
        c.execute("vacuum")
        print(actions[1], c.execute("pragma page_count").fetchall(), c.execute("select count(*) from t").fetchall())
        c.set_authorizer(lambda action, *rest: sqlite3.SQLITE_DENY if action == sqlite3.SQLITE_ATTACH else 0)
        try:
            c.execute("vacuum")
        except sqlite3.DatabaseError as e:
            print(e)
        c.close()
