# SPDX-License-Identifier: MIT
# A connection that is closed while it is used, and what still holds its file afterwards. CPython goes on with the
# closed connection in some of these cases; here each one is a ProgrammingError.
import os
import sqlite3
import tempfile


class Closes:
    def __conform__(self, protocol):
        c.close()
        return 5


class Opens:
    def __iter__(self):
        c.__init__(path)
        return iter([(1,)])


class Values:
    def __len__(self):
        return 1

    def __getitem__(self, index):
        c.close()
        return 5


def rows():
    yield (1,)
    c.close()
    yield (2,)


def convert(data):
    c.close()
    return data


with tempfile.TemporaryDirectory() as directory:
    path = os.path.join(directory, "x.db")
    c = sqlite3.connect(path)
    c.executescript("create table t(a); insert into t values (1), (2)")
    c.close()
    for use in (
        lambda: c.executemany("insert into t values (?)", rows()),
        lambda: c.executemany("insert into t values (?) returning a", rows()),
        lambda: c.executemany("insert into t values (?)", Opens()),
        lambda: c.execute("insert into t values (?)", (Closes(),)),
        lambda: c.execute("select ?, ?", (b"x", Closes())),
        lambda: c.execute("insert into t values (?)", Values()),
        lambda: setattr(c, "text_factory", convert) or c.execute("select 'x', 'y'").fetchall(),
    ):
        c = sqlite3.connect(path)
        try:
            print(use())
        except sqlite3.ProgrammingError as e:
            print(e)
        c.close()
    c = sqlite3.connect(path)
    print(c.execute("select a from t").fetchall())

    # a statement that is still there does not keep the file locked
    c.execute("pragma locking_mode=exclusive")
    print(c.execute("pragma journal_mode=wal").fetchall())
    statement = c("select a from t")
    c.close()
    other = sqlite3.connect(path, timeout=0.05)
    print(other.execute("select a from t").fetchall(), os.path.exists(path + "-wal"))
    other.close()
    print(os.path.exists(path + "-wal"))
