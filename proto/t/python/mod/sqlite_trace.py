# SPDX-License-Identifier: MIT
import sqlite3
cx = sqlite3.connect(":memory:")
cx.execute("create table t(a,b)")
log = []
cx.set_trace_callback(log.append)
cx.execute("insert into t values(?,?)", ("it's", b'a'))
cx.commit()
cx.autocommit = False
cx.close()
print(log)
