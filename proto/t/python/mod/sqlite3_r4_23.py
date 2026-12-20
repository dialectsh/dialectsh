# SPDX-License-Identifier: MIT
import sqlite3
c = sqlite3.connect(":memory:", autocommit=False)
c.execute("create table t(x unique)")
c.commit()
c.execute("insert into t values(1)")
try: c.execute("insert or rollback into t values(1)")
except sqlite3.IntegrityError: pass
try: c.rollback()
except Exception as e: print(type(e).__name__)
else: print("ok")
