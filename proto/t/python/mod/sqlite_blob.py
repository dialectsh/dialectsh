# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:")
c.execute("create table t(v blob)")
c.execute("insert into t values(zeroblob(6))")
with c.blobopen("t", "v", 1) as b:
    b.write(b"ab")
    b[2::2] = b"cd"
    b.seek(-4, 2)
    print(len(b), b.tell(), b.read(), b[0])
print(c.execute("select v from t").fetchone())
c.close()
