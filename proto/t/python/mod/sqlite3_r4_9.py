# SPDX-License-Identifier: MIT
import sqlite3
sqlite3.register_converter("X", lambda b: b)
c = sqlite3.connect(":memory:",detect_types=sqlite3.PARSE_DECLTYPES)
c.execute("create table t(x X)")
c.execute("insert into t values (1.23456789012345)")
print(c.execute("select x from t").fetchone())
