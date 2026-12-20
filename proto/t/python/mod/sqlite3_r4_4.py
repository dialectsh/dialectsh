# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:")
c.execute("pragma encoding='UTF-16'")
c.execute("create table t(x)")
c.execute("insert into t values (?)", (b"abc",))
print(c.execute("select hex(x) from t").fetchone())
