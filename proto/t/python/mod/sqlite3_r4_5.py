# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:")
c.execute("create table t(x)")
try: c.execute("insert into t values (?)")
except sqlite3.ProgrammingError: pass
c.execute("create table tmp(x)")
c.rollback()
print(c.execute("select count(*) from sqlite_master where name='tmp'").fetchone())
